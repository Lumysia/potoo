import Foundation
import PotooInterface

public actor FakeEngineRuntime: EngineRuntime {
    public var silentMods: [WorkshopEntryID] = []
    public var holdingSaves: Set<TitleID> = []

    public func silence(_ mods: [WorkshopEntryID]) {
        silentMods = mods
    }

    public func holdSave(of title: TitleID, _ held: Bool = true) {
        if held { holdingSaves.insert(title) } else { holdingSaves.remove(title) }
    }

    public func holdsSave(of title: TitleID, slot: UserSlot) -> Bool {
        holdingSaves.contains(title)
    }

    struct StoredSave {
        var version: SaveVersion
        var data: Data
        var commits: Int
    }

    struct Fallback {
        var save: StoredSave?
    }

    public nonisolated let engine: EngineID
    let device: DeviceRef
    var clouds: [FakeSaveCloud]
    private(set) var capabilitySet: Set<Capability>
    private var settingDefinitions: [SettingDefinition]
    var saves: [String: StoredSave] = [:]
    var kinds: [TitleID: Set<SaveKind>] = [:]
    private var shared: [TitleID: SharedPlay] = [:]
    var joint: [TitleID: FakeJointSave] = [:]
    var bases: [String: SyncBase] = [:]
    var committed: [String: [Int: Data]] = [:]
    var pending: Set<String> = []
    var provisional: [String: Fallback] = [:]
    var holders: [TitleID: String] = [:]
    var parked: [String: ParkedSave] = [:]
    var cloudExport: (@Sendable () async throws(Reason) -> Void)?
    private var blockers: [Digest: Reason] = [:]
    private var copied: Set<BuildRequestID> = []
    public private(set) var placements: [BuildRequestID: Int] = [:]
    var sessions: [SessionID: FakeEngineSession] = [:]
    public private(set) var adoptedIdentity: String?
    var evidence: [SessionID: SessionEvidence] = [:]
    private var launchFailure: Reason?
    private var startsPlayable = true
    private var networkFails = false
    private(set) var live: Set<SettingID> = []
    private(set) var leavesSound = true
    private var caches: [TitleID: Int64] = [:]

    public init(engine: EngineID = "fake", device: DeviceRef, cloud: FakeSaveCloud? = nil, capabilities: Set<Capability> = [.onlineRooms, .cloudSaves, .resourceMods, .codeMods, .cheats, .inGameOverlay, .screenshots, .sharing, .guests, .amiibo], settings: [SettingDefinition] = FakeSamples.engineSettings) {
        self.engine = engine
        self.device = device
        clouds = cloud.map { [$0] } ?? []
        self.capabilitySet = capabilities
        self.settingDefinitions = settings
    }

    public func place(_ build: InstalledBuild) async throws(Reason) {
        copied.remove(build.request)
        placements[build.request, default: 0] += 1
        do {
            try FileManager.default.createDirectory(at: build.folder, withIntermediateDirectories: true)
            try Data(build.artifact.buildKey.rawValue.utf8).write(to: build.folder.appendingPathComponent("placed"))
        } catch {
            throw Reason(error)
        }
    }

    public func sharesStore(_ build: InstalledBuild) async -> Bool {
        !copied.contains(build.request)
    }

    public func layOutAsCopies(_ build: InstalledBuild) {
        copied.insert(build.request)
    }

    public func onlineServices(of build: InstalledBuild) async -> Set<OnlineService> { [.nex, .npln] }

    public func sharedPlay(of build: InstalledBuild) async -> SharedPlay? {
        shared[build.title]
    }

    public func setSharedPlay(_ play: SharedPlay?, of title: TitleID) {
        shared[title] = play
    }

    public func launchBlocker(of build: InstalledBuild, on device: DeviceInfo) async -> Reason? {
        blockers[build.artifact.buildKey]
    }

    public func block(_ build: InstalledBuild, _ reason: Reason?) {
        blockers[build.artifact.buildKey] = reason
    }

    public func capabilities(of build: InstalledBuild, on device: DeviceInfo) async -> Set<Capability> {
        capabilitySet
    }

    public func settings(of build: InstalledBuild) async throws(Reason) -> [SettingDefinition] {
        settingDefinitions
    }

    public func onlineAccount(for identity: PersonRef) -> String {
        "account-\(identity.rawValue)"
    }

    public func adoptDeviceIdentity(_ identity: String) async throws(Reason) {
        guard !identity.isEmpty else { throw .malformed }
        for session in sessions.values where await session.isRunning { throw .busy }
        adoptedIdentity = identity
    }

    public func findSaves(in source: URL, of title: TitleID?, staging: URL) async throws(Reason) -> [FoundSave] {
        let manager = FileManager.default
        let candidates = Self.saveFolders(in: source)
        var found: [FoundSave] = []
        for folder in candidates {
            guard let data = Self.contents(of: folder.appendingPathComponent("save")) else { continue }
            let staged = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
            do {
                try manager.createDirectory(at: staging, withIntermediateDirectories: true)
                try manager.copyItem(at: folder, to: staged)
            } catch {
                throw Reason(error)
            }
            let isDevice = folder.lastPathComponent.hasSuffix(Self.deviceSuffix)
            let name = String(folder.lastPathComponent.dropLast(isDevice ? Self.deviceSuffix.count : 0))
            let named = name.count == 16 && name.allSatisfy(\.isHexDigit) ? TitleID(name) : nil
            let player = manager.contents(atPath: folder.appendingPathComponent("player").path).map { String(decoding: $0, as: UTF8.self) }
            found.append(FoundSave(title: named ?? title, source: .files, player: player, kind: isDevice ? .device : .player, digest: FakeDigest.of(data), saved: Date(), bytes: Int64(data.count), folder: staged))
        }
        return found
    }

    private static let deviceSuffix = "-device"

    private static func saveFolders(in source: URL, depth: Int = 3) -> [URL] {
        let manager = FileManager.default
        if manager.fileExists(atPath: source.appendingPathComponent("save").path) { return [source] }
        guard depth > 0 else { return [] }
        let inside = (try? manager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)) ?? []
        return inside.sorted { $0.path < $1.path }.flatMap { saveFolders(in: $0, depth: depth - 1) }
    }

    public func layOutSaves(_ copies: SaveCopies, in folder: URL) async throws(Reason) {
        do {
            for (kind, copy) in copies.folders {
                let target = folder.appendingPathComponent(copies.title.rawValue + (kind == .device ? Self.deviceSuffix : ""), isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: copy, to: target)
                try Data(copies.player.utf8).write(to: target.appendingPathComponent("player"))
            }
        } catch {
            throw Reason(error)
        }
    }

    static func contents(of save: URL) -> Data? {
        if let file = FileManager.default.contents(atPath: save.path) { return file }
        guard let walker = FileManager.default.enumerator(atPath: save.path) else { return nil }
        var data = Data()
        for path in walker.compactMap({ $0 as? String }).sorted() {
            data += Data(path.utf8)
            data += FileManager.default.contents(atPath: save.appendingPathComponent(path).path) ?? Data()
        }
        return data.isEmpty ? nil : data
    }

    public func start(_ plan: SessionPlan) async throws(Reason) -> any EngineSession {
        try await beginSaves(plan)
        let session = FakeEngineSession(plan: plan, runtime: self, networked: !networkFails)
        networkFails = false
        sessions[plan.id] = session
        let now = Date()
        evidence[plan.id] = SessionEvidence(session: plan.id, title: plan.build.title, gameBuild: plan.build.artifact.gameBuild, buildRequest: plan.build.request, started: now, lastEvidence: now)
        await session.begin(at: now)
        if let launchFailure {
            self.launchFailure = nil
            await session.end(.launchFailed(launchFailure))
        } else if startsPlayable {
            await session.becomePlayable()
        }
        return session
    }

    public func unsettledSessions() async -> [SessionEvidence] {
        var unsettled: [SessionEvidence] = []
        for (id, entry) in evidence.sorted(by: { $0.value.started < $1.value.started }) where await sessions[id]?.isRunning != true {
            unsettled.append(entry)
        }
        return unsettled
    }

    public func runningSessions() async -> [RunningSession] {
        var running: [RunningSession] = []
        for (id, session) in sessions {
            if await session.isRunning, let entry = evidence[id] { running.append(RunningSession(evidence: entry, session: session)) }
        }
        return running.sorted { $0.evidence.started < $1.evidence.started }
    }

    public func forget(_ session: SessionID) async {
        evidence[session] = nil
        sessions[session] = nil
    }

    public func failNextLaunch(_ reason: Reason) {
        launchFailure = reason
    }

    public func failNextNetwork() {
        networkFails = true
    }

    public func cacheBytes(of title: TitleID) async -> Int64 {
        caches[title] ?? 0
    }

    public func clearCache(of title: TitleID) async throws(Reason) {
        for session in sessions.values where session.plan.build.title == title {
            if await session.isRunning { throw .busy }
        }
        caches[title] = nil
    }

    public func setCacheBytes(_ bytes: Int64, of title: TitleID) {
        caches[title] = bytes
    }

    public func setCapabilities(_ capabilities: Set<Capability>) {
        capabilitySet = capabilities
    }

    public func setLeavesSound(_ leavesSound: Bool) {
        self.leavesSound = leavesSound
    }

    public func setLiveSettings(_ settings: Set<SettingID>) {
        live = settings
    }

    public func setStartsPlayable(_ playable: Bool) {
        startsPlayable = playable
    }

    public func session(_ id: SessionID) -> FakeEngineSession? {
        sessions[id]
    }

    func record(_ event: EngineEvent, of session: SessionID) {
        let now = Date()
        evidence[session]?.lastEvidence = now
        switch event {
        case .playable(let at): evidence[session]?.playable = at
        case .saveCommitted(let commit): evidence[session]?.commits.append(commit)
        case .ended(let outcome, let at):
            evidence[session]?.ended = at
            evidence[session]?.outcome = outcome
        default: break
        }
    }

    func end(_ plan: SessionPlan, _ outcome: SessionOutcome, log: ReplayLog<EngineEvent>) {
        record(.ended(outcome, Date()), of: plan.id)
        log.append(.ended(outcome, Date()))
        log.finish()
    }
}

public actor FakeEngineSession: EngineSession {
    public nonisolated let id: SessionID
    public nonisolated let plan: SessionPlan
    private let runtime: FakeEngineRuntime
    private let log = ReplayLog<EngineEvent>()
    private let overlayHub = EventHub<Void>()
    private var playable = false
    private var running = true
    public private(set) var received: [EngineCommand] = []
    public private(set) var tap: (any GameTap)?
    public private(set) var pictureSize: GamePictureSize?
    /// How often a tap was handed over.
    public private(set) var timesShared = 0
    public nonisolated let port: FakeLANPort?

    init(plan: SessionPlan, runtime: FakeEngineRuntime, networked: Bool) {
        self.id = plan.id
        self.plan = plan
        self.runtime = runtime
        port = networked ? plan.online.map { FakeLANPort(plan: $0.lan) } : nil
    }

    public func lan() -> (any LANPort)? {
        port
    }

    public nonisolated func events() -> AsyncStream<EngineEvent> {
        log.stream()
    }

    public nonisolated func overlayRequests() -> AsyncStream<Void> {
        overlayHub.subscribe()
    }

    public func modsNotStarted() async -> [WorkshopEntryID] {
        await runtime.silentMods
    }

    public func requestOverlay() {
        guard running else { return }
        overlayHub.send(())
    }

    public func send(_ command: EngineCommand) async throws(Reason) {
        guard running else { throw .sessionEnded }
        if case .setting(let setting, _) = command, !(await runtime.live.contains(setting)) {
            throw Reason.unsupported.with(["setting": setting.rawValue])
        }
        if command == .screenshot, !(await runtime.capabilitySet.contains(.screenshots)) {
            throw Reason.unsupported.with(["command": "screenshot"])
        }
        if case .scanAmiibo = command, !(await runtime.capabilitySet.contains(.amiibo)) {
            throw Reason.unsupported.with(["command": "scan-amiibo"])
        }
        if case .leaveSound = command, !(await runtime.leavesSound) { throw .engineTooOldForCalls }
        if case .guest = command, !(await runtime.capabilitySet.contains(.guests)) { throw .engineTooOldForGuests }
        received.append(command)
        if command == .stop {
            await end(.exited)
        }
    }

    public func checkSharing() async throws(Reason) {
        guard running else { throw .sessionEnded }
        guard await runtime.capabilitySet.contains(.sharing) else { throw .engineTooOldToShare }
    }

    public func share(with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason) {
        if tap != nil { try await checkSharing() }
        self.tap = tap
        if tap != nil { timesShared += 1 }
        pictureSize = tap == nil ? nil : size
    }

    public var isRunning: Bool { running }

    public func liveSettings() async -> Set<SettingID> {
        running ? await runtime.live : []
    }

    public let memory = FakeValueSearch()

    public func valueSearch() async -> (any ValueSearch)? {
        running ? memory : nil
    }

    func begin(at date: Date) async {
        await emit(.started(date))
    }

    public func becomePlayable() async {
        guard running, !playable else { return }
        playable = true
        await emit(.playable(Date()))
        await runtime.reachedFirstFrame(plan)
    }

    @discardableResult
    public func commitSave(_ data: Data, part: SavePart? = nil) async -> SaveCommit? {
        guard running else { return nil }
        return await runtime.commit(data, part: part, plan: plan, playable: playable, log: log)
    }

    public func end(_ outcome: SessionOutcome) async {
        guard running else { return }
        running = false
        await port?.end()
        await runtime.end(plan, outcome, log: log)
    }

    public func kill() async {
        running = false
        await port?.end()
        log.finish()
    }

    private func emit(_ event: EngineEvent) async {
        await runtime.record(event, of: id)
        log.append(event)
    }
}
