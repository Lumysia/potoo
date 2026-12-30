import Foundation
import PotooInProcess
import PotooInterface
import PotooParts
import PotooSigning

extension Identifier where Tag == EngineTag {
    public static let nxnative: EngineID = "nxnative"
}

public actor NxnativeRuntime: EngineRuntime {
    struct Running {
        var session: NxnativeSession
        var folder: SessionFolder
        var tail: EventsTail
        var title: TitleID
        /// What a keeper does for a game that runs in a process of its own.
        var here: KeptHere?
    }

    struct KeptHere {
        var alive: FileHandle
        var heartbeat: Task<Void, Never>
        var sender: SessionSender?
    }

    static let minimumOS = OSVersion(26)
    static let amiiboSwitch = "DM_AMIIBO_RANDOM_UID"
    static let keptLogs = 4

    public nonisolated let engine: EngineID = .nxnative
    let places: NxnativePlaces
    let signer: DeviceSigner
    private let starter: any GameStarter
    private let pace: SessionPace
    let saves: any SaveCalls
    private let history: (any SaveHistoryWriter)?
    var running: [SessionID: Running] = [:]
    private var ending: Set<SessionID> = []
    private var starting: TitleID?
    nonisolated let saveWork = Turns<TitleID>()
    private var known: [GameCode: [LaunchEnvironment.Switch: Bool]] = [:]

    #if os(iOS)
    public init(places: NxnativePlaces, signer: DeviceSigner, history: any SaveHistoryWriter) {
        self.init(places: places, signer: signer, starter: FrameworkStarter(copies: places.caches.appendingPathComponent("frameworks", isDirectory: true)), history: history)
    }
    #else
    /// Without a keeper it starts no games and only keeps the saves.
    package init(places: NxnativePlaces, signer: DeviceSigner = .none, keeper: (any SessionKeeper)? = nil) {
        self.init(places: places, signer: signer, starter: KeptStarter(keeper: keeper))
    }
    #endif

    init(places: NxnativePlaces, signer: DeviceSigner = .none, starter: any GameStarter, pace: SessionPace = SessionPace(), saves: (any SaveCalls)? = nil, history: (any SaveHistoryWriter)? = nil) {
        self.places = places
        self.signer = signer
        self.starter = starter
        self.pace = pace
        self.saves = saves ?? platformSaveCalls(places)
        self.history = history
    }

    public func start(_ plan: SessionPlan) async throws(Reason) -> any EngineSession {
        guard running.isEmpty, starting == nil else { throw Reason.busy }
        starting = plan.build.title
        defer { starting = nil }
        await saveWork.take(plan.build.title) {}
        let layout = GameLayout(folder: plan.build.folder)
        if plan.online != nil {
            guard await knows(.vlanPorts, layout.code) else { throw Reason.engineTooOldForRooms }
        }
        var mods = ModStart.read(plan.overlays, build: plan.build.folder, prepared: !starter.runsInThisProcess)
        if plan.online != nil, let mod = mods.lanMod { throw Reason.modNotInRooms.with(["mod": mod]) }
        let kinds = await saveKinds(of: plan.build)
        try await offThePool { [signer] () throws(Reason) in try layout.prepareCode(with: signer) }
        let facts = SessionFacts(session: plan.id, title: plan.build.title, gameBuild: plan.build.artifact.gameBuild, buildRequest: plan.build.request, commitBase: try lastCommitNumber(of: plan.build.title), created: Date())
        do {
            try FileManager.default.createDirectory(at: places.sessions, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        let folder = try SessionFolder.create(facts, in: places.sessions)
        var relay: VlanRelay?
        var tail: EventsTail?
        var alive: FileHandle?
        do throws(Reason) {
            let sends = try await SaveAgreement(plan, kinds: kinds, folder: folder, saves: StartingSaves(calls: saves)).reach()
            let settings = try LauncherSettings(contentsOf: layout.launcherList)
            let friends = LaunchEnvironment.hasFriendList(plan) ? try SessionFriends(file: folder.friends, friends: plan.friends, online: plan.online) : nil
            try mods.lay(build: plan.build.folder, in: folder.url)
            try SaveHolds(card: LaunchEnvironment.storageCard(of: plan.build.title, slot: plan.userSlot, places: places)).add(mods.needs.holdsSaveWhile)
            relay = try plan.online.map { online throws(Reason) in try VlanRelay.start(online.lan) }
            let environment = LaunchEnvironment.make(plan, layout: layout, settings: settings, places: places, folder: folder, deviceUID: DeviceUID.device(places), relay: relay?.port, control: Self.controlPath(of: plan.id), mods: mods)
            try prepareFolders(environment)
            if let save = environment[LaunchEnvironment.Switch.save.rawValue] {
                try UsersRegistry.write(plan.users.mapValues(\.name), save: URL(fileURLWithPath: save, isDirectory: true))
            }
            try folder.write(picture: LaunchEnvironment.picture(of: plan))
            pruneLogs(of: plan.build.title)
            let session = NxnativeSession(id: plan.id, base: facts.commitBase, relay: relay, friends: friends, mods: mods)
            let following = follow(session, in: folder, endsWithEndLine: starter.runsInThisProcess)
            tail = following
            if starter.runsInThisProcess { alive = try AliveLock(file: folder.alive).hold() }
            let start = GameStart(layout: layout, environment: environment, folder: folder, sends: sends, pace: pace) { [weak self] in
                await self?.running[plan.id]?.here?.sender?.hurry()
            }
            let control = try await starter.start(start, overlayRequested: { session.requestOverlay() }) { [weak self] in
                Task { await self?.finish(plan.id) }
            }
            session.attach(control, settings: settings)
            var here: KeptHere?
            if let alive {
                let sender = sends.flatMap { sends in history.map { SessionSender(sends, in: folder, facts, saves: self, history: $0, pace: pace) } }
                here = KeptHere(alive: alive, heartbeat: folder.beating(every: pace.beat), sender: sender)
                await sender?.start()
            }
            running[plan.id] = Running(session: session, folder: folder, tail: following, title: plan.build.title, here: here)
            return session
        } catch {
            tail?.stop()
            relay?.stop()
            alive.map(AliveLock.letGo)
            try? FileManager.default.removeItem(at: folder.url)
            throw error
        }
    }

    func follow(_ session: NxnativeSession, in folder: SessionFolder, endsWithEndLine: Bool) -> EventsTail {
        let id = session.id
        let tail = EventsTail(folder.events) { [weak self] lines in
            guard session.take(lines), endsWithEndLine else { return }
            Task { await self?.finish(id) }
        }
        tail.start()
        return tail
    }

    public func holdsSave(of title: TitleID, slot: UserSlot) async -> Bool {
        let holds = SaveHolds(card: LaunchEnvironment.storageCard(of: title, slot: slot, places: places))
        return (try? await offThePool { () throws(Reason) in holds.isHolding }) ?? false
    }

    public func unsettledSessions() async -> [SessionEvidence] {
        sessionFolders().compactMap { folder -> SessionEvidence? in
            guard let facts = folder.readFacts(), running[facts.session] == nil, !folder.isAlive else { return nil }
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
        try await offThePool { [signer] () throws(Reason) in try Placement.place(build, signer: signer) }
    }

    public func sharesStore(_ build: InstalledBuild) async -> Bool {
        guard let parts = try? PartList(engineData: build.artifact.engineData) else { return false }
        return (try? await offThePool { () throws(Reason) in parts.sharesStore(build) }) ?? false
    }

    public func launchBlocker(of build: InstalledBuild, on device: DeviceInfo) async -> Reason? {
        guard device.os >= Self.minimumOS else { return Reason.unsupported.with(["os": device.os.description]) }
        let layout = GameLayout(folder: build.folder)
        let start = device.deviceClass == .mac ? layout.launcher : layout.framework.appendingPathComponent("DmGame")
        guard FileManager.default.fileExists(atPath: start.path) else { return Reason.notInstalled.with(["missing": "code"]) }
        // An engine without it would read and write every player's save and the device's as the first player's.
        guard await knows(.saveSyncUsers, layout.code) else { return .engineTooOld }
        return signer.blocker(of: layout.bundle)
    }

    private func knows(_ name: LaunchEnvironment.Switch, _ file: URL) async -> Bool {
        let code = GameCode(file)
        if let known = known[code]?[name] { return known }
        let named = (try? await offThePool { () throws(Reason) in code.names(name.rawValue) }) ?? false
        known[code, default: [:]][name] = named
        return named
    }

    public func capabilities(of build: InstalledBuild, on device: DeviceInfo) async -> Set<Capability> {
        var capabilities: Set<Capability> = [.localWireless, .onlineRooms, .cloudSaves, .multipleUserSlots, .cheats, .resourceMods, .codeMods, .codePlugins, .inGameOverlay]
        if device.deviceClass != .mac { capabilities.insert(.screenshots) }
        let switches = (try? LauncherSettings(contentsOf: GameLayout(folder: build.folder).launcherList))?.rows.map(\.env) ?? []
        if switches.contains("DM_HDR") { capabilities.insert(.hdr) }
        if switches.contains(Self.amiiboSwitch) { capabilities.insert(.amiibo) }
        return capabilities
    }

    public func settings(of build: InstalledBuild) async throws(Reason) -> [SettingDefinition] {
        try LauncherSettings(contentsOf: GameLayout(folder: build.folder).launcherList).definitions
    }

    public func setting(switch name: String, value text: String, of build: InstalledBuild) throws(Reason) -> (setting: SettingID, value: SettingValue)? {
        try LauncherSettings(contentsOf: GameLayout(folder: build.folder).launcherList).setting(name, text: text)
    }

    public nonisolated func onlineAccount(for identity: PersonRef) -> String {
        LaunchEnvironment.networkAccount(of: identity)
    }

    /// The engine's own lock keeps other processes out, not this one from itself.
    func workingOnSave<T: Sendable>(of title: TitleID, _ work: @escaping @Sendable () throws(Reason) -> T) async throws(Reason) -> T {
        try await saveWork.take(title) { () async throws(Reason) in
            guard starting != title, !running.values.contains(where: { $0.title == title }) else { throw Reason.busy }
            return try await offThePool(work)
        }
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

    func finish(_ id: SessionID) async {
        guard let entry = running[id], ending.insert(id).inserted else { return }
        defer { ending.remove(id) }
        #if os(iOS)
        let time = await BackgroundTime("cloud save")
        await entry.here?.sender?.finish()
        await time.end()
        #else
        await entry.here?.sender?.finish()
        #endif
        entry.here?.heartbeat.cancel()
        running[id] = nil
        entry.tail.drain()
        entry.tail.stop()
        let exit = entry.folder.readExit()
        entry.session.finish(exit: exit, at: exit?.at ?? Date(), recovering: entry.folder.snapshots, hash: saveHash)
        entry.session.leaveRoom()
        (entry.here?.alive).map(AliveLock.letGo)
    }

    private func prepareFolders(_ environment: [String: String]) throws(Reason) {
        var folders = [LaunchEnvironment.Switch.root, .systemFolder, .grownPipelines, .storageCard].compactMap { environment[$0.rawValue] }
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
