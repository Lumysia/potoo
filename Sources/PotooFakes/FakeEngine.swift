import Foundation
import PotooInterface

/// An engine runtime that plays pretend games. Tests drive each session through
/// `FakeEngineSession`; saves live in memory and sync to a `FakeSaveCloud` the way the
/// engine's own save sync would, under the runtime save rules (slot 1 only, nothing offline,
/// nothing before a first frame, saves from before it provisional).
public actor FakeEngineRuntime: EngineRuntime {
    struct StoredSave {
        var version: SaveVersion
        var data: Data
        var commits: Int
    }

    struct Fallback {
        var save: StoredSave?
    }

    public nonisolated let engine: EngineID
    private let device: DeviceID
    private let cloud: FakeSaveCloud?
    private(set) var capabilitySet: Set<Capability>
    private var settingDefinitions: [SettingDefinition]
    private var saves: [String: StoredSave] = [:]
    private var replaceable: [String: Digest] = [:]
    private var committed: [String: [Int: Data]] = [:]
    private var pending: Set<String> = []
    private var provisional: [String: Fallback] = [:]
    private var blockers: [Digest: Reason] = [:]
    private var copied: Set<BuildRequestID> = []
    /// How many times each build was laid out.
    public private(set) var placements: [BuildRequestID: Int] = [:]
    private var sessions: [SessionID: FakeEngineSession] = [:]
    public private(set) var adoptedIdentity: String?
    private var evidence: [SessionID: SessionEvidence] = [:]
    private var launchFailure: Reason?
    private var startsPlayable = true
    private(set) var live: Set<SettingID> = []
    private var caches: [TitleID: Int64] = [:]

    public init(engine: EngineID = "fake", device: DeviceID, cloud: FakeSaveCloud? = nil, capabilities: Set<Capability> = [.onlineRooms, .cloudSaves, .resourceMods, .codeMods, .cheats, .inGameOverlay, .screenshots, .amiibo], settings: [SettingDefinition] = FakeSamples.engineSettings) {
        self.engine = engine
        self.device = device
        self.cloud = cloud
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

    /// Makes a build count as laid out in copies of the stored chunks, until it is placed again.
    public func layOutAsCopies(_ build: InstalledBuild) {
        copied.insert(build.request)
    }

    public func launchBlocker(of build: InstalledBuild, on device: DeviceInfo) async -> Reason? {
        blockers[build.artifact.buildKey]
    }

    /// Makes a build unlaunchable, as an engine or interface change would.
    public func block(_ build: InstalledBuild, _ reason: Reason?) {
        blockers[build.artifact.buildKey] = reason
    }

    public func capabilities(of build: InstalledBuild, on device: DeviceInfo) async -> Set<Capability> {
        capabilitySet
    }

    public func settings(of build: InstalledBuild) async throws(Reason) -> [SettingDefinition] {
        settingDefinitions
    }

    public func saveReport(of title: TitleID, slot: UserSlot, cloudFolder: URL) async throws(Reason) -> SaveReport {
        SaveReport(local: local(Self.key(title, slot))?.version, cloud: await cloud?.stored(title, slot: slot)?.version)
    }

    public func sendSave(of title: TitleID, slot: UserSlot, cloudFolder: URL) async throws(Reason) -> Bool {
        let key = Self.key(title, slot)
        for session in sessions.values where session.plan.build.title == title {
            if await session.isRunning { throw .busy }
        }
        guard slot.syncsToCloud, let cloud, provisional[key] == nil, pending.contains(key), let save = saves[key] else { return true }
        guard await cloud.replace(title, slot: slot, ifCurrent: replaceable[key], with: save.data, version: save.version) else { return false }
        replaceable[key] = save.version.digest
        pending.remove(key)
        return true
    }

    public func snapshotSave(of title: TitleID, slot: UserSlot, commit: Int, to folder: URL) async throws(Reason) {
        guard let data = committed[Self.key(title, slot)]?[commit] else { throw .notFound }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent("save"))
        } catch {
            throw Reason(error)
        }
    }

    public func exportCloudSave(of title: TitleID, slot: UserSlot, cloudFolder: URL, to folder: URL) async throws(Reason) {
        guard let stored = await cloud?.stored(title, slot: slot) else { throw .notFound }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try stored.data.write(to: folder.appendingPathComponent("save"))
        } catch {
            throw Reason(error)
        }
    }

    public func exportLocalSave(of title: TitleID, slot: UserSlot, to folder: URL) async throws(Reason) {
        guard let save = local(Self.key(title, slot)) else { throw .notFound }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try save.data.write(to: folder.appendingPathComponent("save"))
        } catch {
            throw Reason(error)
        }
    }

    public func onlineAccount(for identity: PersonID) -> String {
        "account-\(identity.rawValue)"
    }

    public func adoptDeviceIdentity(_ identity: String) async throws(Reason) {
        guard !identity.isEmpty else { throw .malformed }
        for session in sessions.values where await session.isRunning { throw .busy }
        adoptedIdentity = identity
    }

    public func restoreSave(of title: TitleID, slot: UserSlot, from folder: URL) async throws(Reason) -> SaveVersion {
        for session in sessions.values where session.plan.build.title == title {
            if await session.isRunning { throw .busy }
        }
        guard let data = Self.contents(of: folder.appendingPathComponent("save")) else { throw .notFound }
        let version = SaveVersion(digest: FakeDigest.of(data), modified: Date(), device: device)
        saves[Self.key(title, slot)] = StoredSave(version: version, data: data, commits: saves[Self.key(title, slot)]?.commits ?? 0)
        pending.insert(Self.key(title, slot))
        return version
    }

    /// Finds `source` itself when it holds a `save`, else each folder in it that does; a folder
    /// named by a title id names the game.
    public func findSaves(in source: URL, of title: TitleID?, staging: URL) async throws(Reason) -> [FoundSave] {
        let manager = FileManager.default
        let candidates = manager.fileExists(atPath: source.appendingPathComponent("save").path)
            ? [source]
            : ((try? manager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path }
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
            let name = folder.lastPathComponent
            let named = name.count == 16 && name.allSatisfy(\.isHexDigit) ? TitleID(name.uppercased()) : nil
            found.append(FoundSave(title: named ?? title, source: .files, player: nil, digest: FakeDigest.of(data), saved: Date(), bytes: Int64(data.count), folder: staged))
        }
        return found
    }

    private static func contents(of save: URL) -> Data? {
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
        let key = Self.key(plan.build.title, plan.userSlot)
        if let fallback = provisional.removeValue(forKey: key) {
            saves[key] = fallback.save
        }
        if plan.userSlot.syncsToCloud, plan.saves.cloudFolder != nil, plan.saves.choice != .offline, let cloud {
            let stored = await cloud.stored(plan.build.title, slot: plan.userSlot)
            guard stored?.version.digest == plan.saves.against else { throw .cloudChanged }
            if plan.saves.choice == .cloud, let stored {
                saves[key] = StoredSave(version: stored.version, data: stored.data, commits: saves[key]?.commits ?? 0)
                pending.remove(key)
            }
        }
        replaceable[key] = plan.saves.against
        let session = FakeEngineSession(plan: plan, runtime: self)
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

    /// The next launch fails before its first frame with `reason`.
    public func failNextLaunch(_ reason: Reason) {
        launchFailure = reason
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

    /// Sets how much the engine has cached for a game, as play would build it up.
    public func setCacheBytes(_ bytes: Int64, of title: TitleID) {
        caches[title] = bytes
    }

    /// The settings sessions can change while they run, as the iOS framework allows.
    public func setLiveSettings(_ settings: Set<SettingID>) {
        live = settings
    }

    /// Whether new sessions reach their first frame on their own.
    public func setStartsPlayable(_ playable: Bool) {
        startsPlayable = playable
    }

    public func session(_ id: SessionID) -> FakeEngineSession? {
        sessions[id]
    }

    /// Sets a slot's local save, as if written on this device earlier.
    public func setLocalSave(_ data: Data, of title: TitleID, slot: UserSlot = .primary, modified: Date = Date()) {
        saves[Self.key(title, slot)] = StoredSave(version: SaveVersion(digest: FakeDigest.of(data), modified: modified, device: device), data: data, commits: saves[Self.key(title, slot)]?.commits ?? 0)
    }

    public func localSaveData(of title: TitleID, slot: UserSlot = .primary) -> Data? {
        saves[Self.key(title, slot)]?.data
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

    func commit(_ data: Data, plan: SessionPlan, playable: Bool, log: ReplayLog<EngineEvent>) async -> SaveCommit? {
        guard !log.isFinished, evidence[plan.id]?.ended == nil else { return nil }
        let key = Self.key(plan.build.title, plan.userSlot)
        if !playable, provisional[key] == nil {
            provisional[key] = Fallback(save: saves[key])
        }
        let number = (saves[key]?.commits ?? 0) + 1
        let version = SaveVersion(digest: FakeDigest.of(data), modified: Date(), device: device)
        saves[key] = StoredSave(version: version, data: data, commits: number)
        committed[key, default: [:]][number] = data
        pending.insert(key)
        let commit = SaveCommit(slot: plan.userSlot, number: number, digest: version.digest, at: version.modified)
        record(.saveCommitted(commit), of: plan.id)
        log.append(.saveCommitted(commit))
        if playable { await uploadPending(plan) }
        return commit
    }

    func end(_ plan: SessionPlan, _ outcome: SessionOutcome, log: ReplayLog<EngineEvent>) {
        record(.ended(outcome, Date()), of: plan.id)
        log.append(.ended(outcome, Date()))
        log.finish()
    }

    func reachedFirstFrame(_ plan: SessionPlan) async {
        provisional[Self.key(plan.build.title, plan.userSlot)] = nil
        await uploadPending(plan)
    }

    private func uploadPending(_ plan: SessionPlan) async {
        let key = Self.key(plan.build.title, plan.userSlot)
        guard pending.contains(key), let save = saves[key], plan.userSlot.syncsToCloud, plan.saves.cloudFolder != nil, plan.saves.choice != .offline, let cloud else { return }
        guard await cloud.replace(plan.build.title, slot: plan.userSlot, ifCurrent: replaceable[key], with: save.data, version: save.version) else { return }
        replaceable[key] = save.version.digest
        pending.remove(key)
    }

    private func local(_ key: String) -> StoredSave? {
        if let fallback = provisional[key] { return fallback.save }
        return saves[key]
    }

    private static func key(_ title: TitleID, _ slot: UserSlot) -> String {
        "\(title)/\(slot.rawValue)"
    }
}

/// One pretend session. Tests make the game reach its first frame, commit saves, send packets,
/// end, or be killed by the system without a word.
public actor FakeEngineSession: EngineSession {
    public nonisolated let id: SessionID
    public nonisolated let plan: SessionPlan
    private let runtime: FakeEngineRuntime
    private let log = ReplayLog<EngineEvent>()
    private let overlayHub = EventHub<Void>()
    private var playable = false
    private var running = true
    public private(set) var received: [EngineCommand] = []
    /// The game's side of its room's virtual LAN, when it plays in a room.
    public nonisolated let port: FakeLANPort?

    init(plan: SessionPlan, runtime: FakeEngineRuntime) {
        self.id = plan.id
        self.plan = plan
        self.runtime = runtime
        port = plan.online.map { FakeLANPort(plan: $0.lan) }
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

    /// The player presses the game's menu button.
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
        received.append(command)
        if command == .stop {
            await end(.exited)
        }
    }

    public var isRunning: Bool { running }

    public func liveSettings() async -> Set<SettingID> {
        running ? await runtime.live : []
    }

    /// The session's memory, the same one for as long as it runs.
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

    /// Commits a save; nil once the session ended, as a game that is gone writes nothing.
    @discardableResult
    public func commitSave(_ data: Data) async -> SaveCommit? {
        guard running else { return nil }
        return await runtime.commit(data, plan: plan, playable: playable, log: log)
    }

    public func end(_ outcome: SessionOutcome) async {
        guard running else { return }
        running = false
        await port?.end()
        await runtime.end(plan, outcome, log: log)
    }

    /// The system kills the game: no "ended", only the evidence left behind.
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
