#if os(macOS) || os(Linux)
import Foundation
import PotooInterface
import PotooNxnative

public actor GameAppRuntime: EngineRuntime {
    public nonisolated let engine: EngineID
    private let games: any GameAppEngine
    private let root: URL
    let saves: any SharedSaves
    private let pace: SessionPace
    private var running: [SessionID: GameAppSession] = [:]
    private var starting: TitleID?
    private let settling = Turns<SessionID>()

    package init(_ games: any GameAppEngine, places: NxnativePlaces, saves: NxnativeRuntime) {
        self.init(games, root: places.root.appendingPathComponent(games.id.rawValue, isDirectory: true), saves: saves, pace: SessionPace())
    }

    package init(_ games: any GameAppEngine, root: URL, saves: any SharedSaves, pace: SessionPace) {
        engine = games.id
        self.games = games
        self.root = root
        self.saves = saves
        self.pace = pace
    }

    public func place(_ build: InstalledBuild) async throws(Reason) {
        let artifact = try NxnativeArtifact(engineData: build.artifact.engineData)
        let games = games, title = title(build.title)
        try await offThePool { () throws(Reason) in
            try Placement.lay(artifact.entries, of: build, in: build.folder.standardizedFileURL)
            _ = try games.game(in: build.folder, title: title)
        }
    }

    public func sharesStore(_ build: InstalledBuild) async -> Bool {
        guard let artifact = try? NxnativeArtifact(engineData: build.artifact.engineData) else { return false }
        return (try? await offThePool { () throws(Reason) in Placement.sharesStore(artifact.entries, of: build) }) ?? false
    }

    public func launchBlocker(of build: InstalledBuild, on device: DeviceInfo) async -> Reason? {
        guard device.deviceClass == .mac, device.os >= games.minimumOS else { return Reason.unsupported.with(["os": device.os.description]) }
        do {
            return try games.game(in: build.folder, title: title(build.title)).canKeep(await saveKinds(of: build)) ? nil : Reason.unsupported.with(["save": "device"])
        } catch {
            return error
        }
    }

    public func capabilities(of build: InstalledBuild, on device: DeviceInfo) async -> Set<Capability> {
        games.capabilities.union([.cloudSaves, .multipleUserSlots])
    }

    public func settings(of build: InstalledBuild) async throws(Reason) -> [SettingDefinition] { [] }

    public func saveKinds(of build: InstalledBuild) async -> Set<SaveKind> {
        SaveKinds.read((try? Data(contentsOf: games.control(in: build.folder))) ?? Data())
    }

    public func sharedPlay(of build: InstalledBuild) async -> SharedPlay? { nil }

    public func onlineAccount(for identity: PersonRef) async -> String { "" }

    public func holdsSave(of title: TitleID, slot: UserSlot) -> Bool { false }

    public func start(_ plan: SessionPlan) async throws(Reason) -> any EngineSession {
        guard running.isEmpty, starting == nil else { throw Reason.busy }
        guard plan.online == nil else { throw Reason.unsupported.with(["online": "room"]) }
        let title = plan.build.title
        starting = title
        defer { starting = nil }
        for folder in folders() where folder.readFacts()?.title == title {
            guard !folder.isAlive else { throw Reason.busy }
            _ = await settle(folder)
        }
        let game = try games.game(in: plan.build.folder, title: self.title(title)), home = game.home, kinds = await saveKinds(of: plan.build)
        guard game.canKeep(kinds) else { throw Reason.unsupported.with(["save": "device"]) }
        try home.prepare()
        let facts = SessionFacts(session: plan.id, title: title, gameBuild: plan.build.artifact.gameBuild, buildRequest: plan.build.request, commitBase: try await saves.lastCommit(of: title), created: Date())
        let folder = try SessionFolder.create(facts, in: sessions)
        do throws(Reason) {
            let users = await saves.consoleUsers(of: plan)
            guard let playing = users[plan.userSlot] else { throw Reason.unexpected.with(["missing": "user"]) }
            let played = try await SavePlacing(plan: plan, kinds: kinds, game: game, folder: folder, saves: saves).place(users)
            let taken = plan.overlays.filter { $0.role.capability.map(games.capabilities.contains) ?? false }
            let mods = taken.filter { $0.role == .gameFiles }.map(\.location), cheats = taken.last { $0.role == .cheats }?.location
            try await offThePool { () throws(Reason) in
                try home.lay(mods: mods)
                try home.lay(cheats: cheats, of: facts.gameBuild)
            }
            let record = PlayRecord(home: home.name, saves: played, cheats: cheats)
            try folder.write(record)
            let named = Set(plan.users.keys).union([plan.userSlot]).sorted()
            let players = named.compactMap { slot in users[slot].map { GamePlayer(id: $0, name: plan.users[slot]?.name ?? "", isPlaying: $0 == playing) } }
            let launch = try game.launch(players, inheriting: ProcessInfo.processInfo.environment)
            let session = GameAppSession(facts, engine: engine, folder: folder, home: home, record: record, saves: saves, cloud: plan.saves.cloud, pace: pace, modsLeftOut: modsLeftOut(of: plan.overlays))
            running[plan.id] = session
            let process = try PlayedGame.start(launch, alive: AliveLock(file: folder.alive)) { [weak self] exit in
                Task { await self?.finish(plan.id, exit) }
            }
            folder.write(processID: process.pid)
            await session.play(process)
            return session
        } catch {
            running[plan.id] = nil
            try? FileManager.default.removeItem(at: folder.url)
            throw error
        }
    }

    private func modsLeftOut(of overlays: [LaunchOverlay]) -> [WorkshopEntryID] {
        var entries: [WorkshopEntryID] = []
        for overlay in overlays where [.gameFiles, .codePlugins].contains(overlay.role) && !entries.contains(overlay.entry) {
            if let needed = overlay.role.capability, !games.capabilities.contains(needed) { entries.append(overlay.entry) }
        }
        return entries
    }

    private func finish(_ id: SessionID, _ exit: ExitRecord?, seen: Date? = nil) async {
        guard let session = running[id] else { return }
        await session.finish(exit, seen: seen)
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
                    let seen = Date()
                    Task { await self?.finish(facts.session, nil, seen: seen) }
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

    func settleSessions(of title: TitleID) async {
        for folder in folders() where !folder.isAlive && folder.readFacts()?.title == title { _ = await settle(folder) }
    }

    private func settle(_ folder: SessionFolder) async -> SessionEvidence? {
        guard let facts = folder.readFacts(), let session = session(of: folder, facts) else { return nil }
        return await settling.take(facts.session) {
            if !FileManager.default.fileExists(atPath: folder.closed.path) { await session.finish(folder.readExit()) }
            return await session.evidence()
        }
    }

    private func session(of folder: SessionFolder, _ facts: SessionFacts) -> GameAppSession? {
        guard let record = folder.readPlayed() else { return nil }
        return GameAppSession(facts, engine: engine, folder: folder, home: games.home(record.home, title: title(facts.title)), record: record, saves: saves, cloud: nil, pace: pace)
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
        games.caches(title: self.title(title)).filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func refuseWhilePlayed(_ title: TitleID) throws(Reason) {
        guard starting != title, !running.values.contains(where: { $0.title == title }) else { throw Reason.busy }
    }

    private var sessions: URL { root.appendingPathComponent("sessions", isDirectory: true) }

    private func title(_ title: TitleID) -> URL {
        root.appendingPathComponent("titles", isDirectory: true).appendingPathComponent(title.rawValue, isDirectory: true)
    }

    private func folders() -> [SessionFolder] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: sessions.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted().map { SessionFolder(url: sessions.appendingPathComponent($0, isDirectory: true)) }
    }
}
#endif
