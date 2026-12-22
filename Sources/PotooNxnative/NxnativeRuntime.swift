import Foundation
import PotooInterface

extension Identifier where Tag == EngineTag {
    public static let nxnative: EngineID = "nxnative"
}

public actor NxnativeRuntime: EngineRuntime {
    struct Running {
        var session: NxnativeSession
        var folder: SessionFolder
        var tail: EventsTail
        var heartbeat: Task<Void, Never>
        var title: TitleID
    }

    static let minimumOS = OSVersion(26)
    /// A game's settings list has this row only when the game reads amiibo and its engine can scan them for the app.
    static let amiiboSwitch = "DM_AMIIBO_RANDOM_UID"
    static let keptLogs = 4

    public nonisolated let engine: EngineID = .nxnative
    let places: NxnativePlaces
    private let starter: any GameStarter
    private let heartbeatInterval: Duration
    private let saves: any SaveCalls
    var running: [SessionID: Running] = [:]
    private var starting: TitleID?
    private var saveWork: [TitleID: Int] = [:]
    private var waitingForSaveWork: [CheckedContinuation<Void, Never>] = []

    public init(places: NxnativePlaces) {
        #if os(iOS)
        self.init(places: places, starter: FrameworkStarter(copies: places.caches.appendingPathComponent("frameworks", isDirectory: true)), heartbeat: .seconds(60))
        #else
        self.init(places: places, starter: ChildProcessStarter(), heartbeat: .seconds(60))
        #endif
    }

    init(places: NxnativePlaces, starter: any GameStarter, heartbeat: Duration, saves: (any SaveCalls)? = nil) {
        self.places = places
        self.starter = starter
        self.heartbeatInterval = heartbeat
        self.saves = saves ?? platformSaveCalls(places)
    }

    public func start(_ plan: SessionPlan) async throws(Reason) -> any EngineSession {
        guard running.isEmpty, starting == nil else { throw Reason.busy }
        starting = plan.build.title
        defer { starting = nil }
        await saveWorkEnds(of: plan.build.title)
        let layout = GameLayout(folder: plan.build.folder)
        try await checkCloud(plan)
        #if os(macOS)
        try? await offThePool { () throws(Reason) in try GameIdentity(app: layout.app).apply() }
        #endif
        let facts = SessionFacts(session: plan.id, title: plan.build.title, gameBuild: plan.build.artifact.gameBuild, buildRequest: plan.build.request, capture: plan.capture, commitBase: try lastCommitNumber(of: plan.build.title), created: Date())
        do {
            try FileManager.default.createDirectory(at: places.sessions, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        let folder = try SessionFolder.create(facts, in: places.sessions)
        let settings: LauncherSettings
        do throws(Reason) {
            settings = try LauncherSettings(contentsOf: layout.launcherList)
        } catch {
            try? FileManager.default.removeItem(at: folder.url)
            throw error
        }
        let friends: SessionFriends?
        let relay: VlanRelay?
        do throws(Reason) {
            friends = LaunchEnvironment.hasFriendList(plan) ? try SessionFriends(file: folder.friends, friends: plan.friends, online: plan.online) : nil
            relay = try plan.online.map { online throws(Reason) in try VlanRelay.start(online.lan) }
        } catch {
            try? FileManager.default.removeItem(at: folder.url)
            throw error
        }
        let environment = LaunchEnvironment.make(plan, layout: layout, settings: settings, places: places, folder: folder, deviceUID: DeviceUID.of(plan, places: places), relay: relay?.port, control: Self.controlPath(of: plan.id))
        let alive: FileHandle
        do throws(Reason) {
            try prepareFolders(environment)
            if case .play = plan.purpose, let save = environment[LaunchEnvironment.Switch.save.rawValue] {
                try UsersRegistry.write(plan.users.mapValues(\.name), save: URL(fileURLWithPath: save, isDirectory: true))
            }
            try folder.write(picture: LaunchEnvironment.picture(of: plan))
            pruneLogs(of: plan.build.title)
            alive = try folder.holdAlive()
        } catch {
            relay?.stop()
            try? FileManager.default.removeItem(at: folder.url)
            throw error
        }
        defer { try? alive.close() }
        let session = NxnativeSession(id: plan.id, base: facts.commitBase, relay: relay, friends: friends)
        let tail = follow(session, in: folder, endsWithEndLine: starter.endsWithEndLine)
        let control: any GameControl
        do throws(Reason) {
            control = try await starter.start(layout, environment: environment, alive: alive, overlayRequested: { session.requestOverlay() }) { [weak self] exit in
                Task { await self?.finish(plan.id, exit: exit) }
            }
        } catch {
            tail.stop()
            relay?.stop()
            try? FileManager.default.removeItem(at: folder.url)
            throw error
        }
        if let pid = control.processID { folder.write(processID: pid) }
        session.attach(control, settings: settings)
        running[plan.id] = Running(session: session, folder: folder, tail: tail, heartbeat: heartbeat(folder), title: plan.build.title)
        return session
    }

    func follow(_ session: NxnativeSession, in folder: SessionFolder, endsWithEndLine: Bool) -> EventsTail {
        let id = session.id
        let tail = EventsTail(folder.events) { [weak self] lines in
            guard session.take(lines), endsWithEndLine else { return }
            Task { await self?.finish(id, exit: nil) }
        }
        tail.start()
        return tail
    }

    public func unsettledSessions() async -> [SessionEvidence] {
        sessionFolders().compactMap { folder -> SessionEvidence? in
            guard let facts = folder.readFacts(), facts.capture == nil, running[facts.session] == nil, !folder.isAlive else { return nil }
            return settledHistory(of: folder, facts: facts).evidence(facts, heartbeat: folder.readHeartbeat(), exit: folder.readExit())
        }
    }

    public func forget(_ session: SessionID) async {
        guard running[session] == nil else { return }
        let folder = SessionFolder(url: places.sessions.appendingPathComponent(session.rawValue, isDirectory: true))
        if let facts = folder.readFacts(), let history = folder.history() {
            do throws(Reason) {
                try CommitNumbers(places.title(facts.title)).record(history.lastCommitNumber)
            } catch {
                return
            }
        }
        try? FileManager.default.removeItem(at: folder.url)
    }

    public func place(_ build: InstalledBuild) async throws(Reason) {
        try await offThePool { () throws(Reason) in try Placement.place(build) }
    }

    public func sharesStore(_ build: InstalledBuild) async -> Bool {
        (try? await offThePool { () throws(Reason) in Placement.sharesStore(build) }) ?? false
    }

    public func launchBlocker(of build: InstalledBuild, on device: DeviceInfo) async -> Reason? {
        guard device.os >= Self.minimumOS else { return Reason.unsupported.with(["os": device.os.description]) }
        let layout = GameLayout(folder: build.folder)
        let code = device.deviceClass == .mac ? layout.launcher : layout.framework.appendingPathComponent("DmGame")
        guard FileManager.default.fileExists(atPath: code.path) else { return Reason.notInstalled.with(["missing": "code"]) }
        return nil
    }

    public func capabilities(of build: InstalledBuild, on device: DeviceInfo) async -> Set<Capability> {
        var capabilities: Set<Capability> = [.localWireless, .onlineRooms, .cloudSaves, .multipleUserSlots, .cheats, .resourceMods, .codeMods, .inGameOverlay]
        if device.deviceClass != .mac { capabilities.insert(.screenshots) }
        let switches = (try? LauncherSettings(contentsOf: GameLayout(folder: build.folder).launcherList))?.rows.map(\.env) ?? []
        if switches.contains("DM_HDR") { capabilities.insert(.hdr) }
        if switches.contains(Self.amiiboSwitch) { capabilities.insert(.amiibo) }
        return capabilities
    }

    public func settings(of build: InstalledBuild) async throws(Reason) -> [SettingDefinition] {
        try LauncherSettings(contentsOf: GameLayout(folder: build.folder).launcherList).definitions
    }

    /// The setting and value an older launcher's switch assignment stands for in `build`, so old
    /// choices can be carried over; nil when the build doesn't offer that switch or value.
    public func setting(switch name: String, value text: String, of build: InstalledBuild) throws(Reason) -> (setting: SettingID, value: SettingValue)? {
        try LauncherSettings(contentsOf: GameLayout(folder: build.folder).launcherList).setting(name, text: text)
    }

    public func saveReport(of title: TitleID, slot: UserSlot, cloudFolder: URL) async throws(Reason) -> SaveReport {
        let saves = saves
        return try await offThePool { () throws(Reason) in try saves.report(of: title, slot: slot, cloudFolder: cloudFolder) }
    }

    public func exportCloudSave(of title: TitleID, slot: UserSlot, cloudFolder: URL, to folder: URL) async throws(Reason) {
        let saves = saves
        try await offThePool { () throws(Reason) in try saves.exportCloud(of: title, slot: slot, cloudFolder: cloudFolder, to: folder) }
    }

    public func sendSave(of title: TitleID, slot: UserSlot, cloudFolder: URL) async throws(Reason) -> Bool {
        let saves = saves
        return try await workingOnSave(of: title) { () throws(Reason) in try saves.send(of: title, slot: slot, cloudFolder: cloudFolder) }
    }

    public nonisolated func onlineAccount(for identity: PersonID) -> String {
        LaunchEnvironment.networkAccount(of: identity)
    }

    public func snapshotSave(of title: TitleID, slot: UserSlot, commit: Int, to folder: URL) async throws(Reason) {
        guard let snapshot = snapshotFolder(of: title, slot: slot, commit: commit) else { throw Reason.notFound.with(["commit": String(commit)]) }
        try await offThePool { () throws(Reason) in try SaveCopy.clone(snapshot, into: folder) }
    }

    private func snapshotFolder(of title: TitleID, slot: UserSlot, commit: Int) -> URL? {
        if let entry = running.values.first(where: { $0.title == title }), let name = entry.session.history.snapshots[slot]?[commit] {
            return entry.folder.snapshots.appendingPathComponent(name)
        }
        for folder in sessionFolders() {
            guard let facts = folder.readFacts(), facts.title == title, !folder.isAlive, let name = settledHistory(of: folder, facts: facts).snapshots[slot]?[commit] else { continue }
            return folder.snapshots.appendingPathComponent(name)
        }
        return nil
    }

    public func exportLocalSave(of title: TitleID, slot: UserSlot, to folder: URL) async throws(Reason) {
        let saves = saves
        try await workingOnSave(of: title) { () throws(Reason) in try saves.exportLocal(of: title, slot: slot, to: folder) }
    }

    private func workingOnSave<T: Sendable>(of title: TitleID, _ work: @escaping @Sendable () throws(Reason) -> T) async throws(Reason) -> T {
        guard starting != title, !running.values.contains(where: { $0.title == title }) else { throw Reason.busy }
        saveWork[title, default: 0] += 1
        defer { saveWorkEnded(of: title) }
        return try await offThePool(work)
    }

    private func saveWorkEnded(of title: TitleID) {
        let left = saveWork[title, default: 1] - 1
        saveWork[title] = left > 0 ? left : nil
        guard left <= 0 else { return }
        let waiting = waitingForSaveWork
        waitingForSaveWork = []
        for continuation in waiting { continuation.resume() }
    }

    private func saveWorkEnds(of title: TitleID) async {
        while saveWork[title] != nil {
            await withCheckedContinuation { waitingForSaveWork.append($0) }
        }
    }

    private func checkCloud(_ plan: SessionPlan) async throws(Reason) {
        guard case .play = plan.purpose, plan.saves.choice != .offline, let cloud = plan.saves.cloudFolder else { return }
        let report = try await saveReport(of: plan.build.title, slot: plan.userSlot, cloudFolder: cloud)
        guard report.cloud?.digest == plan.saves.against else { throw Reason.cloudChanged }
    }

    public func cacheBytes(of title: TitleID) async -> Int64 {
        let folder = places.cache(of: title)
        let paths = (try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? []
        return paths.reduce(0) { total, path in
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(path).path),
                  attributes[.type] as? FileAttributeType == .typeRegular else { return total }
            return total + ((attributes[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }

    public func clearCache(of title: TitleID) async throws(Reason) {
        guard !running.values.contains(where: { $0.title == title }) else { throw Reason.busy }
        let folder = places.cache(of: title)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            throw Reason(error)
        }
    }

    public func adoptDeviceIdentity(_ identity: String) async throws(Reason) {
        guard DeviceUID.valid(identity) else { throw Reason.malformed }
        guard running.isEmpty else { throw Reason.busy }
        try DeviceUID.adopt(identity.lowercased(), places: places)
    }

    public func restoreSave(of title: TitleID, slot: UserSlot, from folder: URL) async throws(Reason) -> SaveVersion {
        let saves = saves
        return try await workingOnSave(of: title) { () throws(Reason) in try saves.restore(of: title, slot: slot, from: folder) }
    }

    public func findSaves(in source: URL, of title: TitleID?, staging: URL) async throws(Reason) -> [FoundSave] {
        let saves = saves
        return try await offThePool { () throws(Reason) in
            try SaveFinder(staging: staging, hash: { save throws(Reason) in try saves.hash(of: save) }).find(in: source, of: title)
        }
    }

    func lastCommitNumber(of title: TitleID) throws(Reason) -> Int {
        let kept = sessionFolders().compactMap { folder -> Int? in
            guard let facts = folder.readFacts(), facts.title == title else { return nil }
            return folder.history()?.lastCommitNumber
        }
        return max(try CommitNumbers(places.title(title)).last(), kept.max() ?? 0)
    }

    func settledHistory(of folder: SessionFolder, facts: SessionFacts) -> SessionHistory {
        var history = SessionHistory(folder.readLines(), base: facts.commitBase)
        _ = history.recover(in: folder.snapshots, hash: saveHash)
        return history
    }

    private var saveHash: (URL) -> String? {
        let saves = saves
        return { save in try? saves.hash(of: save) }
    }

    func finish(_ id: SessionID, exit: ExitRecord?) {
        guard let entry = running.removeValue(forKey: id) else { return }
        entry.heartbeat.cancel()
        if let exit { entry.folder.write(exit) }
        entry.tail.drain()
        entry.tail.stop()
        entry.session.finish(exit: exit, at: exit?.at ?? Date(), recovering: entry.folder.snapshots, hash: saveHash)
        entry.session.leaveRoom()
    }

    func heartbeat(_ folder: SessionFolder) -> Task<Void, Never> {
        let interval = heartbeatInterval
        return Task {
            while !Task.isCancelled {
                folder.beat(Date())
                try? await Task.sleep(for: interval)
            }
        }
    }

    private func prepareFolders(_ environment: [String: String]) throws(Reason) {
        var folders = [LaunchEnvironment.Switch.root, .systemFolder, .grownPipelines].compactMap { environment[$0.rawValue] }
        if let log = environment[LaunchEnvironment.Switch.log.rawValue] { folders.append(URL(fileURLWithPath: log).deletingLastPathComponent().path) }
        do {
            for path in folders {
                try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            }
        } catch {
            throw Reason(error)
        }
    }

    private func pruneLogs(of title: TitleID) {
        let manager = FileManager.default
        let logs = (try? manager.contentsOfDirectory(at: places.logs(of: title), includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let modified = { (log: URL) in (try? log.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        for log in logs.sorted(by: { modified($0) > modified($1) }).dropFirst(Self.keptLogs - 1) {
            try? manager.removeItem(at: log)
        }
    }

    func sessionFolders() -> [SessionFolder] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: places.sessions.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted().map { SessionFolder(url: places.sessions.appendingPathComponent($0, isDirectory: true)) }
    }
}

extension SessionPlan {
    var capture: CaptureID? {
        guard case .capture(let id, _) = purpose else { return nil }
        return id
    }
}
