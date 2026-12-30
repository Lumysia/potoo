import Foundation
import PotooInterface
import PotooKeeping
import PotooParts

public actor GameAppRuntime: EngineRuntime {
    public nonisolated let engine: EngineID
    let games: any GameAppEngine
    private let root: URL
    let saves: any SharedSaves
    private let keeper: any SessionKeeper
    private let launcher: any GameLauncher
    private let signer: (any BundleSigner)?
    private let settler: GameKeeper
    private let pace: SessionPace
    private var running: [SessionID: GameAppSession] = [:]
    private var starting: TitleID?
    private let settling = Turns<SessionID>()

    package init(_ games: any GameAppEngine, places: EngineFolders, saves: any SharedSaves, keeper: any SessionKeeper, launcher: any GameLauncher, signer: (any BundleSigner)? = nil) {
        self.init(games, root: places.folder(of: games.id), saves: saves, keeper: keeper, launcher: launcher, signer: signer, pace: SessionPace())
    }

    package init(_ games: any GameAppEngine, root: URL, saves: any SharedSaves, keeper: any SessionKeeper, launcher: any GameLauncher, signer: (any BundleSigner)? = nil, pace: SessionPace) {
        engine = games.id
        self.games = games
        self.root = root
        self.saves = saves
        self.keeper = keeper
        self.launcher = launcher
        self.signer = signer
        settler = GameKeeper(games, root: root, saves: saves)
        self.pace = pace
    }

    public func place(_ build: InstalledBuild) async throws(Reason) {
        let parts = try PartList(engineData: build.artifact.engineData)
        let games = games, title = title(build.title)
        try await offThePool { () throws(Reason) in try parts.lay(build, in: build.folder.standardizedFileURL) }
        try await games.ready(for: build.folder)
        try await offThePool { [signer] () throws(Reason) in
            _ = try games.game(in: build.folder, title: title)
            if let code = games.codeInApp(of: build.folder) { try signer?.prepare(bundle: code) }
        }
    }

    public func sharesStore(_ build: InstalledBuild) async -> Bool {
        guard let parts = try? PartList(engineData: build.artifact.engineData) else { return false }
        return (try? await offThePool { () throws(Reason) in parts.sharesStore(build) }) ?? false
    }

    public func launchBlocker(of build: InstalledBuild, on device: DeviceInfo) async -> Reason? {
        guard games.runs(on: device.deviceClass), device.os >= games.minimumOS else { return Reason.unsupported.with(["os": device.os.description]) }
        do {
            guard try games.game(in: build.folder, title: title(build.title)).canKeep(await saveKinds(of: build)) else { return Reason.unsupported.with(["save": "device"]) }
            return games.codeInApp(of: build.folder).flatMap { signer?.blocker(ofBundle: $0) }
        } catch {
            return error
        }
    }

    public func capabilities(of build: InstalledBuild, on device: DeviceInfo) async -> Set<Capability> {
        games.capabilities(of: build.title).union([.cloudSaves, .multipleUserSlots])
    }

    public func settings(of build: InstalledBuild) async throws(Reason) -> [SettingDefinition] { games.settings }

    public func saveKinds(of build: InstalledBuild) async -> Set<SaveKind> {
        games.saveKinds(in: build.folder)
    }

    public func sharedPlay(of build: InstalledBuild) async -> SharedPlay? { games.sharedPlay(of: build) }

    public func onlineServices(of build: InstalledBuild) async -> Set<OnlineService> { games.onlineServices(in: build.folder) }

    public func onlineAccount(for identity: PersonRef) async -> String { "" }

    public func holdsSave(of title: TitleID, slot: UserSlot) -> Bool { false }

    public func start(_ plan: SessionPlan) async throws(Reason) -> any EngineSession {
        guard running.isEmpty, starting == nil else { throw Reason.busy }
        let title = plan.build.title
        starting = title
        defer { starting = nil }
        for folder in folders() where folder.readFacts()?.title == title {
            guard !folder.isAlive else { throw Reason.busy }
            _ = await settle(folder)
        }
        try await games.ready(for: plan.build.folder)
        let game = try games.game(in: plan.build.folder, title: self.title(title)), home = game.home, kinds = await saveKinds(of: plan.build)
        guard game.canKeep(kinds) else { throw Reason.unsupported.with(["save": "device"]) }
        try await offThePool { [games, signer] () throws(Reason) in
            if let code = games.codeInApp(of: plan.build.folder) { try signer?.prepare(bundle: code) }
        }
        try home.prepare()
        let facts = SessionFacts(session: plan.id, title: title, gameBuild: plan.build.artifact.gameBuild, buildRequest: plan.build.request, commitBase: try await saves.lastCommit(of: title), created: Date())
        let place = plan.online.map { GameRoom(session: plan.id, lan: $0.lan) }
        let room = try place.map { gameRoom throws(Reason) in try games.join(gameRoom) }
        let folder: SessionFolder
        do throws(Reason) {
            folder = try SessionFolder.create(facts, in: sessions)
        } catch {
            room?.end()
            throw error
        }
        do throws(Reason) {
            let users = await saves.consoleUsers(of: plan)
            guard let playing = users[plan.userSlot] else { throw Reason.unexpected.with(["missing": "user"]) }
            let sends = try await SaveAgreement(plan, kinds: kinds, folder: folder, saves: saves).reach()
            let played = try await SavePlacing(plan: plan, kinds: kinds, game: game, folder: folder, saves: saves).place(users)
            try await OtherSaves(plan: plan, home: home, folder: folder, saves: saves).lay()
            let taken = plan.overlays.filter { $0.role.capability.map(games.capabilities.contains) ?? false }
            let mods = taken.filter { $0.role == .gameFiles }.map(\.location), cheats = taken.last { $0.role == .cheats }?.location
            try await offThePool { () throws(Reason) in
                try home.lay(mods: mods)
                try home.lay(cheats: cheats, of: facts.gameBuild)
                try home.lay(settings: plan.settings)
            }
            let record = PlayRecord(home: home.name, saves: played, cheats: cheats)
            try folder.write(record)
            let named = Set(plan.users.keys).union([plan.userSlot]).sorted()
            let players = named.compactMap { slot in users[slot].map { GamePlayer(id: $0, name: plan.users[slot]?.name ?? "", isPlaying: $0 == playing) } }
            let launch = try game.launch(players, in: place, inheriting: ProcessInfo.processInfo.environment)
            let pid = try await keeper.start(SessionJob(launch: launch, sends: sends, pace: pace), in: folder, of: engine)
            guard let played = launcher.running(pid, alive: AliveLock(file: folder.alive)) else { throw Reason.launchFailed.with(["phase": "keeper"]) }
            return follow(GameAppSession(facts, folder: folder, game: played, home: home, live: games.liveSettings, room: room, modsLeftOut: modsLeftOut(of: plan.overlays)))
        } catch {
            room?.end()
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

    private func follow(_ session: GameAppSession) -> GameAppSession {
        running[session.id] = session
        session.folder.ended { [weak self] gone in
            Task { await self?.finish(session, gone) }
        }
        return session
    }

    private func finish(_ session: GameAppSession, _ gone: Date) async {
        _ = await settle(session.folder, gone: gone)
        running[session.id] = nil
        session.finish()
    }

    public func runningSessions() async -> [RunningSession] {
        var found: [RunningSession] = []
        for folder in folders() {
            guard let facts = folder.readFacts() else { continue }
            if let session = running[facts.session] ?? adopt(folder, facts) { found.append(RunningSession(evidence: session.evidence(), session: session)) }
        }
        return found
    }

    private func adopt(_ folder: SessionFolder, _ facts: SessionFacts) -> GameAppSession? {
        guard starting != facts.title, folder.isAlive, let pid = folder.readProcessID(), let record = folder.readPlayed(), let game = launcher.running(pid, alive: AliveLock(file: folder.alive)) else { return nil }
        return follow(GameAppSession(facts, folder: folder, game: game, home: settler.home(record, of: facts.title), live: games.liveSettings))
    }

    public func unsettledSessions() async -> [SessionEvidence] {
        var found: [SessionEvidence] = []
        for folder in folders() {
            guard let facts = folder.readFacts(), running[facts.session] == nil, starting != facts.title, !folder.isAlive else { continue }
            if let evidence = await settle(folder) { found.append(evidence) }
        }
        return found
    }

    func settleSessions(of title: TitleID) async {
        for folder in folders() where folder.readFacts()?.title == title && !folder.isAlive { _ = await settle(folder) }
    }

    /// Finishes what a keeper that is gone left open.
    private func settle(_ folder: SessionFolder, gone: Date? = nil) async -> SessionEvidence? {
        guard let facts = folder.readFacts() else { return nil }
        return await settling.take(facts.session) {
            guard let watch = settler.watch(folder, pace: pace) else { return nil }
            if !FileManager.default.fileExists(atPath: folder.closed.path) { await watch.finish(folder.readExit(), seen: gone) }
            return await watch.evidence()
        }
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

    private func title(_ title: TitleID) -> URL { settler.title(title) }

    private func folders() -> [SessionFolder] { SessionFolder.all(in: sessions) }
}
