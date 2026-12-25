#if os(macOS) || os(Linux)
import Foundation
import PotooInterface
import PotooNxnative

/// Runs the apps the MacNativeGames ports build. A port is a whole app of its own: it is started
/// with a home folder of Potoo's, and plays the save every engine shares.
public actor MacNativeRuntime: EngineRuntime {
    static let minimumOS = OSVersion(26)

    public nonisolated let engine: EngineID = .macNative
    let root: URL
    let saves: any SharedSaves
    private let screenshots: URL?
    private let pace: SessionPace
    private var running: [SessionID: MacNativeSession] = [:]
    private var starting: TitleID?
    private let settling = Turns<SessionID>()

    public init(places: NxnativePlaces, saves: NxnativeRuntime) {
        self.init(root: places.root.appendingPathComponent("macnative", isDirectory: true), saves: saves, screenshots: places.screenshots, pace: SessionPace())
    }

    init(root: URL, saves: any SharedSaves, screenshots: URL?, pace: SessionPace) {
        self.root = root
        self.saves = saves
        self.screenshots = screenshots
        self.pace = pace
    }

    public func place(_ build: InstalledBuild) async throws(Reason) {
        let artifact = try NxnativeArtifact(engineData: build.artifact.engineData)
        try await offThePool { () throws(Reason) in
            try Placement.lay(artifact.entries, of: build, in: build.folder.standardizedFileURL)
            _ = try PlacedPort(in: build.folder)
        }
    }

    public func sharesStore(_ build: InstalledBuild) async -> Bool {
        guard let artifact = try? NxnativeArtifact(engineData: build.artifact.engineData) else { return false }
        return (try? await offThePool { () throws(Reason) in Placement.sharesStore(artifact.entries, of: build) }) ?? false
    }

    public func launchBlocker(of build: InstalledBuild, on device: DeviceInfo) async -> Reason? {
        guard device.deviceClass == .mac, device.os >= Self.minimumOS else { return Reason.unsupported.with(["os": device.os.description]) }
        do {
            return try PlacedPort(in: build.folder).port.canKeep(await saveKinds(of: build)) ? nil : Reason.unsupported.with(["save": "device"])
        } catch {
            return error
        }
    }

    public func capabilities(of build: InstalledBuild, on device: DeviceInfo) async -> Set<Capability> {
        [.cloudSaves, .multipleUserSlots]
    }

    public func settings(of build: InstalledBuild) async throws(Reason) -> [SettingDefinition] { [] }

    public func saveKinds(of build: InstalledBuild) async -> Set<SaveKind> {
        SaveKinds.read((try? Data(contentsOf: PlacedPort.folder(in: build.folder).appendingPathComponent(MacNativePort.control))) ?? Data())
    }

    public func sharedPlay(of build: InstalledBuild) async -> SharedPlay? { nil }

    public func onlineAccount(for identity: PersonRef) async -> String { "" }

    public func start(_ plan: SessionPlan) async throws(Reason) -> any EngineSession {
        guard running.isEmpty, starting == nil else { throw Reason.busy }
        let title = plan.build.title
        starting = title
        defer { starting = nil }
        for folder in folders() where folder.readFacts()?.title == title {
            guard !folder.isAlive else { throw Reason.busy }
            _ = await settle(folder)
        }
        let placed = try PlacedPort(in: plan.build.folder), port = placed.port, kinds = await saveKinds(of: plan.build)
        guard port.canKeep(kinds) else { throw Reason.unsupported.with(["save": "device"]) }
        let home = GameHome(title: self.title(title), dataFolder: port.dataFolder)
        try home.prepare()
        let facts = SessionFacts(session: plan.id, title: title, gameBuild: plan.build.artifact.gameBuild, buildRequest: plan.build.request, commitBase: try await saves.lastCommit(of: title), created: Date())
        let folder = try SessionFolder.create(facts, in: sessions)
        do throws(Reason) {
            let users = await saves.consoleUsers(of: plan)
            guard let playing = users[plan.userSlot] else { throw Reason.unexpected.with(["missing": "user"]) }
            let played = try await SavePlacing(plan: plan, kinds: kinds, port: port, home: home, folder: folder, saves: saves).place(users)
            try folder.write(PlayRecord(dataFolder: home.dataFolder, saves: played))
            let named = Set(plan.users.keys).union([plan.userSlot]).sorted()
            try home.write(named.compactMap { slot in users[slot].map { ($0, plan.users[slot]?.name ?? "") } }, playing: playing)
            let session = MacNativeSession(facts, folder: folder, home: home, played: played, saves: saves, cloud: plan.saves.cloud, pace: pace)
            if let screenshots { try? FileManager.default.createDirectory(at: screenshots, withIntermediateDirectories: true) }
            let environment = GameEnvironment.make(home, screenshots: screenshots, inheriting: ProcessInfo.processInfo.environment)
            running[plan.id] = session
            let game = try PlayedGame.start(placed.launcher, environment: environment, alive: AliveLock(file: folder.alive)) { [weak self] exit in
                Task { await self?.finish(plan.id, exit) }
            }
            folder.write(processID: game.pid)
            await session.play(game)
            return session
        } catch {
            running[plan.id] = nil
            try? FileManager.default.removeItem(at: folder.url)
            throw error
        }
    }

    private func finish(_ id: SessionID, _ exit: ExitRecord?) async {
        guard let session = running[id] else { return }
        await session.finish(exit)
        running[id] = nil
    }

    public func runningSessions() async -> [RunningSession] {
        var found: [RunningSession] = []
        for folder in folders() {
            guard let facts = folder.readFacts() else { continue }
            if running[facts.session] == nil {
                guard starting != facts.title, folder.isAlive, let pid = folder.readProcessID(), let session = session(of: folder, facts) else { continue }
                running[facts.session] = session
                let alive = AliveLock(file: folder.alive)
                await session.play(PlayedGame(pid: pid) { alive.isHeld })
                alive.released { [weak self] in
                    Task { await self?.finish(facts.session, nil) }
                }
            }
            if let session = running[facts.session] { found.append(RunningSession(evidence: await session.evidence(), session: session)) }
        }
        return found
    }

    public func unsettledSessions() async -> [SessionEvidence] {
        var found: [SessionEvidence] = []
        for folder in folders() where !folder.isAlive {
            guard let facts = folder.readFacts(), running[facts.session] == nil, starting != facts.title else { continue }
            if let evidence = await settle(folder) { found.append(evidence) }
        }
        return found
    }

    /// A game that outlived the app saved with nobody watching.
    private func settle(_ folder: SessionFolder) async -> SessionEvidence? {
        guard let facts = folder.readFacts(), let session = session(of: folder, facts) else { return nil }
        return await settling.take(facts.session) {
            if !FileManager.default.fileExists(atPath: folder.closed.path) { await session.finish(folder.readExit()) }
            return await session.evidence()
        }
    }

    private func session(of folder: SessionFolder, _ facts: SessionFacts) -> MacNativeSession? {
        guard let record = folder.readPlayed() else { return nil }
        return MacNativeSession(facts, folder: folder, home: GameHome(title: title(facts.title), dataFolder: record.dataFolder), played: record.saves, saves: saves, cloud: nil, pace: pace)
    }

    public func forget(_ session: SessionID) async {
        guard running[session] == nil else { return }
        try? FileManager.default.removeItem(at: sessions.appendingPathComponent(session.rawValue, isDirectory: true))
    }

    public func snapshotSave(of title: TitleID, part: SavePart, commit: Int, to folder: URL) async throws(Reason) {
        for kept in folders() {
            guard let facts = kept.readFacts(), facts.title == title, let name = kept.history()?.snapshots[part]?[commit] else { continue }
            return try await offThePool { () throws(Reason) in try SaveCopy.clone(kept.snapshots.appendingPathComponent(name, isDirectory: true), into: folder) }
        }
        throw Reason.notFound.with(["commit": String(commit)])
    }

    public func cacheBytes(of title: TitleID) async -> Int64 {
        caches(of: title).reduce(0) { total, cache in
            let paths = (try? FileManager.default.subpathsOfDirectory(atPath: cache.path)) ?? []
            return paths.reduce(total) { sum, path in
                let attributes = try? FileManager.default.attributesOfItem(atPath: cache.appendingPathComponent(path).path)
                return attributes?[.type] as? FileAttributeType == .typeRegular ? sum + ((attributes?[.size] as? NSNumber)?.int64Value ?? 0) : sum
            }
        }
    }

    public func clearCache(of title: TitleID) async throws(Reason) {
        try refuseWhilePlayed(title)
        do {
            for cache in caches(of: title) { try FileManager.default.removeItem(at: cache) }
        } catch {
            throw Reason(error)
        }
    }

    private func caches(of title: TitleID) -> [URL] {
        let shared = GameHome(title: self.title(title), dataFolder: "").shared
        let games = (try? FileManager.default.contentsOfDirectory(at: shared, includingPropertiesForKeys: nil)) ?? []
        return games.map { $0.appendingPathComponent("shader-cache", isDirectory: true) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func refuseWhilePlayed(_ title: TitleID) throws(Reason) {
        guard starting != title, !running.values.contains(where: { $0.title == title }) else { throw Reason.busy }
    }

    private var sessions: URL { root.appendingPathComponent("sessions", isDirectory: true) }

    func title(_ title: TitleID) -> URL {
        root.appendingPathComponent("titles", isDirectory: true).appendingPathComponent(title.rawValue, isDirectory: true)
    }

    private func folders() -> [SessionFolder] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: sessions.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted().map { SessionFolder(url: sessions.appendingPathComponent($0, isDirectory: true)) }
    }
}
#endif
