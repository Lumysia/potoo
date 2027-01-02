import BurrowCore
import Foundation
import GRDB
import PotooBurrow
import PotooInterface

public actor PlaySessionsModule: PlaySessions {
    public struct Parts: Sendable {
        public var library: any GameLibrary
        public var installer: any Installer
        public var saves: any Saves
        public var settings: any SettingsStore
        public var overlays: [any LaunchOverlays]
        public var engines: EngineRegistry
        public var rooms: (any Rooms)?
        public var players: (any Players)?
        public var player: PlayerID?
        public var pictures: (any PlayerPictures)?
        public var photos: (any PlayerPhotos)?
        /// How long after the game is playable its mods are asked whether they started.
        public var modStartGrace = Duration.seconds(5)

        public init(library: any GameLibrary, installer: any Installer, saves: any Saves, settings: any SettingsStore, overlays: [any LaunchOverlays], engines: EngineRegistry, rooms: (any Rooms)?, players: (any Players)? = nil, player: PlayerID? = nil, pictures: (any PlayerPictures)? = nil, photos: (any PlayerPhotos)? = nil) {
            self.library = library
            self.installer = installer
            self.saves = saves
            self.settings = settings
            self.overlays = overlays
            self.engines = engines
            self.rooms = rooms
            self.players = players
            self.player = player
            self.pictures = pictures
            self.photos = photos
        }
    }

    private struct Running {
        var summary: ActiveSession
        var connection: any EngineSession
        var listsFriends: Bool
    }

    private let database: any DatabaseWriter
    private let device: DeviceInfo
    private let parts: Parts
    private var ring: (@Sendable () async -> String?)?
    private var running: Running?
    private var leavesSound = false
    private var starting = false
    private var watchers: [SessionID: Task<Void, Never>] = [:]
    private var startedSignals: [SessionID: AsyncStream<Void>] = [:]
    private let recordSync: RecordSync
    private var identity: PersonRef?
    private var inbound: Task<Void, Never>?
    private var friends: PlayingFriends?
    private var friendWatcher: Task<Void, Never>?
    let presence = PlayingPresence()
    private let hub = EventHub<SessionChange>()
    private var companions: [SessionID: Set<PersonRef>] = [:]

    public init(database: any DatabaseWriter, device: DeviceInfo, parts: Parts) throws(Reason) {
        self.database = database
        self.device = device
        self.parts = parts
        recordSync = RecordSync(PlayTables.outbox, in: database)
        do {
            try PlayTables.migrator().migrate(database)
        } catch {
            throw Reason(error)
        }
    }

    public func start(_ request: LaunchRequest, decisions: any LaunchDecisions) async throws(Reason) -> SessionID {
        guard running == nil, !starting else { throw .busy }
        starting = true
        defer { starting = false }
        try await settleEvidence(blocking: request.title)
        let elsewhere = await presence.playingElsewhere(request.title)
        let listsFriends = await listsFriends(in: request.room)
        let known = try await parts.me()?.person
        let launch = try await LaunchPreparation.prepare(request, on: device, parts: parts, decisions: decisions, history: try await records(of: request.title), onlineIdentity: identity ?? known, friends: listsFriends ? await currentFriends() : [], ring: await ring?(), playingElsewhere: elsewhere)
        let plan = launch.plan
        let followed = launch.followed
        let connection: any EngineSession
        do throws(Reason) {
            connection = try await followed.runtime.start(plan)
        } catch {
            LaunchPreparation.log.problem("start session=\(plan.id.rawValue) reason=\(error.code)")
            throw error
        }
        LaunchPreparation.log.note("start session=\(plan.id.rawValue) phase=engine-started")
        let capabilities = await followed.runtime.capabilities(of: plan.build, on: device)
        follow(connection, followed, summary: ActiveSession(id: plan.id, title: request.title, started: Date(), room: followed.room, capabilities: capabilities), listsFriends: listsFriends)
        if leavesSound { _ = await leaveSound(toCall: true) }
        if let room = followed.room, let rooms = parts.rooms {
            do throws(Reason) {
                try await rooms.attach(connection, to: room)
            } catch {
                LaunchPreparation.log.problem("start session=\(plan.id.rawValue) phase=attach reason=\(error.code)")
                startedSignals[plan.id] = nil
                await end(connection)
                throw error
            }
        }
        if let started = startedSignals.removeValue(forKey: plan.id) {
            for await _ in started { break }
        }
        return plan.id
    }

    public func seat(for title: TitleID, in kind: RoomState.Kind) async throws(Reason) -> SeatRequest {
        guard let identity else { throw .noOnlineIdentity }
        guard let build = await parts.installer.state(of: title).current else { throw .notInstalled }
        return try await parts.seat(for: build, under: kind == .public ? .random() : identity)
    }

    public func compatibility(of title: TitleID) async throws(Reason) -> RoomCompatibility {
        guard let build = await parts.installer.state(of: title).current else { throw .notInstalled }
        return try await parts.compatibility(of: build)
    }

    public func play(_ title: TitleID) async -> PlayAction {
        let launch = await parts.installer.launchAvailability(of: title)
        var capabilities: Set<Capability> = [], services: Set<OnlineService> = [], modWantsLAN = false
        if let build = await parts.installer.state(of: title).current, let runtime = try? parts.engines.runtime(for: build) {
            capabilities = await runtime.capabilities(of: build, on: device)
            services = await runtime.onlineServices(of: build)
            for source in parts.overlays where !modWantsLAN {
                modWantsLAN = (try? await source.overlays(for: title, build: build.artifact.gameBuild))?.contains { $0.needs?.wantsLAN == true } ?? false
            }
        }
        return PlayAction.decide(title, launch: launch, capabilities: capabilities, services: services, modWantsLAN: modWantsLAN, onlineIdentity: identity)
    }

    public func liveSettings() async -> Set<SettingID> {
        await running?.connection.liveSettings() ?? []
    }

    public func valueSearch() async -> (any ValueSearch)? {
        await running?.connection.valueSearch()
    }

    public func cheatsChanged(of title: TitleID) async {
        guard let running, running.summary.title == title else { return }
        try? await running.connection.send(.cheatsChanged)
    }

    public func applyLive(_ value: SettingValue, to setting: SettingID) async throws(Reason) {
        guard let running else { throw .sessionEnded }
        try await running.connection.send(.setting(setting, value))
    }

    public func showOverlay(_ shown: Bool) async {
        guard let running else { return }
        try? await running.connection.send(.overlay(shown ? .shown(over: running.summary) : .hidden))
    }

    public func bringForward() async throws(Reason) {
        guard let running else { throw .sessionEnded }
        try await running.connection.send(.bringForward)
    }

    public func takeScreenshot() async throws(Reason) {
        guard let running else { throw .sessionEnded }
        try await running.connection.send(.screenshot)
    }

    public func leaveSound(toCall: Bool) async -> Bool {
        leavesSound = toCall
        guard let running else { return true }
        let isDone = (try? await running.connection.send(.leaveSound(toCall))) != nil
        if !isDone { leavesSound = false }
        return isDone
    }

    public func checkSharing() async throws(Reason) {
        guard let running else { throw .sessionEnded }
        try await running.connection.checkSharing()
    }

    public func share(with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason) {
        guard let running else { throw .sessionEnded }
        try await running.connection.share(with: tap, at: size)
    }

    public func guest(_ number: Int, holds pad: PadState?) async throws(Reason) {
        guard let running else { throw .sessionEnded }
        try await running.connection.send(.guest(number, pad))
    }

    public func scanAmiibo(_ file: URL) async throws(Reason) {
        guard let running else { throw .sessionEnded }
        try await running.connection.send(.scanAmiibo(file))
    }

    public func stop() async {
        try? await running?.connection.send(.stop)
    }

    private func end(_ connection: any EngineSession) async {
        do throws(Reason) {
            try await connection.send(.stop)
        } catch {
            LaunchPreparation.log.problem("stop session=\(connection.id.rawValue) reason=\(error.code)")
            return
        }
        await waitUntilSettled(connection.id)
    }

    public func current() async -> ActiveSession? {
        running?.summary
    }

    public func waitUntilSettled(_ session: SessionID) async {
        await watchers[session]?.value
    }

    public func records(of title: TitleID?) async throws(Reason) -> [PlayRecord] {
        do {
            return try await database.read { db in try PlayTables.records(of: title, in: db) }
        } catch {
            throw Reason(error)
        }
    }

    public func playTime(of title: TitleID) async throws(Reason) -> Duration {
        try await records(of: title).playTime
    }

    public func settleUnfinished() async {
        await presence.publish(nil)
        await adoptRunning()
        await LaunchPreparation.log.attempt("settle") { try await settleEvidence(blocking: nil) }
    }

    public func importRecords(_ records: [PlayRecord]) async throws(Reason) -> Int {
        let added: Int
        do {
            added = try await database.write { db in
                var added = 0
                for record in records where try PlayTables.insert(record, in: db) {
                    try PlayTables.outbox.write(record, in: db)
                    added += 1
                }
                return added
            }
        } catch {
            throw Reason(error)
        }
        if added > 0 { await recordSync.send() }
        return added
    }

    public nonisolated func changes() -> AsyncStream<SessionChange> {
        hub.subscribe()
    }

    public func showRing(from provider: @escaping @Sendable () async -> String?) {
        ring = provider
    }

    public func connect(_ data: AppData, as me: PeerDevice, directory: FriendDirectory, events: @escaping @Sendable () -> AsyncStream<BurrowEvent>) async {
        recordSync.connect(data)
        identity = PersonRef(me.person)
        let friends = PlayingFriends(directory: directory, events: events)
        self.friends = friends
        friendWatcher?.cancel()
        let changes = friends.changes()
        friendWatcher = Task { [weak self] in
            for await _ in changes {
                await self?.sendFriends()
            }
        }
        await presence.connect(data, as: me)
        inbound?.cancel()
        let kind = GrowingSet<PlayRecord>(PlayRecord.self)
        inbound = Task { [weak self] in
            for await records in data.changes(in: kind) {
                await self?.receive(records)
            }
        }
        await recordSync.send()
        if let current = await LaunchPreparation.log.attempt("read-records", { try await data.elements(in: kind) }) {
            await receive(current)
        }
    }

    public func disconnect() async {
        friendWatcher?.cancel()
        friendWatcher = nil
        friends = nil
        inbound?.cancel()
        inbound = nil
        recordSync.disconnect()
        await presence.disconnect()
    }

    private func currentFriends() async -> [SessionFriend] {
        await friends?.current() ?? []
    }

    private func listsFriends(in room: RoomRef?) async -> Bool {
        guard let room else { return true }
        return await parts.rooms?.state(of: room)?.kind == .friends
    }

    private func sendFriends() async {
        guard let running, running.listsFriends else { return }
        let friends = await currentFriends()
        do throws(Reason) {
            try await running.connection.send(.friends(friends))
        } catch {
            LaunchPreparation.log.note("friends session=\(running.summary.id.rawValue) reason=\(error.code)")
        }
    }

    private func receive(_ records: Set<PlayRecord>) async {
        await LaunchPreparation.log.attempt("take-records") {
            try await database.write { db in
                for record in records { _ = try PlayTables.insert(record, in: db) }
            }
        }
    }

    private func follow(_ connection: any EngineSession, _ followed: Followed, summary: ActiveSession, listsFriends: Bool) {
        running = Running(summary: summary, connection: connection, listsFriends: listsFriends)
        let started = AsyncStream<Void>.makeStream()
        startedSignals[followed.id] = started.stream
        watchers[followed.id] = Task {
            await self.watch(connection, followed, started: started.continuation)
        }
    }

    private func adoptRunning() async {
        guard running == nil else { return }
        for engine in parts.engines.all {
            for found in await engine.runtime.runningSessions() where running == nil {
                let evidence = found.evidence
                var followed: Followed
                do throws(Reason) {
                    followed = try await Followed.adopting(evidence, runtime: engine.runtime, parts: parts)
                } catch {
                    LaunchPreparation.log.problem("session=\(evidence.session.rawValue) phase=adopt reason=\(error.code)")
                    continue
                }
                if evidence.playable == nil {
                    followed.held = evidence.commits
                } else {
                    followed.unrecorded = await recordSaves(evidence.commits, of: followed) != nil
                }
                follow(found.session, followed, summary: ActiveSession(id: evidence.session, title: evidence.title, started: evidence.started, playable: evidence.playable), listsFriends: false)
                startedSignals[evidence.session] = nil
            }
        }
    }

    private func settleEvidence(blocking title: TitleID?) async throws(Reason) {
        var blocked: Reason?
        for engine in parts.engines.all {
            for evidence in await engine.runtime.unsettledSessions() {
                let followed: Followed
                do throws(Reason) {
                    followed = try await Followed.adopting(evidence, runtime: engine.runtime, parts: parts)
                } catch {
                    LaunchPreparation.log.problem("session=\(evidence.session.rawValue) phase=settle reason=\(error.code)")
                    if evidence.title == title { blocked = error }
                    continue
                }
                let saves = evidence.playable == nil ? [] : evidence.commits
                let failure = await recordSaves(saves, of: followed)
                let outcome = evidence.outcome ?? .killed
                if followed.firstLaunch, evidence.playable == nil, outcome.failedToRun {
                    await parts.installer.firstLaunchEnded(evidence.title, request: evidence.buildRequest, playable: false)
                }
                let record = PlayRecord(session: evidence.session, title: evidence.title, device: device.id, gameBuild: evidence.gameBuild, started: evidence.started, playable: evidence.playable, ended: evidence.ended ?? evidence.lastEvidence, outcome: outcome, lastSave: saves.last { $0.isProgress(of: followed.slot) })
                var activity: FriendActivity?
                if let playable = evidence.playable { activity = await startedPlaying(followed, at: playable) }
                if await settle(record, activity: activity), failure == nil {
                    await forget(evidence.session, runtime: engine.runtime)
                }
                if let failure, evidence.title == title { blocked = failure }
            }
        }
        if let blocked { throw blocked }
    }

    private func recordSaves(_ commits: [SaveCommit], of session: Followed) async -> Reason? {
        for commit in commits {
            do throws(Reason) {
                try await parts.saves.committed(session.title, commit, session: session.id, gameBuild: session.gameBuild)
            } catch {
                return error
            }
        }
        return nil
    }

    private func startedPlaying(_ session: Followed, at playable: Date) async -> FriendActivity? {
        guard await parts.settings.value(of: ActivityKind.startedPlaying.setting, for: nil)?.value != .bool(false) else { return nil }
        return FriendActivity(id: "play/\(session.id)", kind: .startedPlaying, title: session.title, gameName: session.gameName, at: playable)
    }

    private struct SessionSaves {
        var last: SaveCommit?
        var held: [SaveCommit]
        var unrecorded: Bool
    }

    private func keep(_ commits: [SaveCommit], of launch: Followed, in saves: inout SessionSaves) async {
        saves.last = commits.last { $0.isProgress(of: launch.slot) } ?? saves.last
        guard !saves.unrecorded else { return }
        saves.unrecorded = await recordSaves(commits, of: launch) != nil
    }

    private func forget(_ session: SessionID, runtime: any EngineRuntime) async {
        await runtime.forget(session)
    }

    private func watch(_ connection: any EngineSession, _ launch: Followed, started: AsyncStream<Void>.Continuation) async {
        let id = launch.id
        let title = launch.title
        var playable: Date?
        var saves = SessionSaves(last: launch.lastSave, held: launch.held, unrecorded: launch.unrecorded)
        var beginning = Date()
        var activity: FriendActivity?
        let requests = forwardOverlayRequests(of: connection)
        let seats = launch.room.flatMap { followSeats(of: $0, in: id) }
        var modCheck: Task<Void, Never>?
        defer {
            modCheck?.cancel()
            requests.cancel()
            seats?.cancel()
            companions[id] = nil
        }
        for await event in connection.events() {
            switch event {
            case .started(let at):
                LaunchPreparation.log.note("session=\(id.rawValue) phase=started")
                beginning = at
                hub.send(.started(id))
                started.finish()
            case .playable(let at):
                LaunchPreparation.log.note("session=\(id.rawValue) phase=playable ms=\(Int64(at.timeIntervalSince(beginning) * 1000))")
                playable = at
                running?.summary.playable = at
                await presence.publish(PlayingStatus(title: title, gameName: launch.gameName, since: at))
                activity = await startedPlaying(launch, at: at)
                if launch.firstLaunch, let request = launch.request { await parts.installer.firstLaunchEnded(title, request: request, playable: true) }
                hub.send(.playable(id))
                modCheck = reportModsNotStarted(by: connection, of: title)
                let held = saves.held
                saves.held = []
                await keep(held, of: launch, in: &saves)
            case .saveCommitted(let commit):
                if playable == nil { saves.held.append(commit) } else { await keep([commit], of: launch, in: &saves) }
            case .ended(let outcome, let at):
                if let room = launch.room { await meet(room, in: id) }
                let playedWith = companions[id].flatMap { $0.isEmpty ? nil : $0 }
                LaunchPreparation.log.note("session=\(id.rawValue) phase=ended outcome=\(outcome.logName) with=\(playedWith?.count ?? 0)")
                started.finish()
                if launch.firstLaunch, playable == nil, outcome.failedToRun, let request = launch.request { await parts.installer.firstLaunchEnded(title, request: request, playable: false) }
                let record = PlayRecord(session: id, title: title, device: device.id, gameBuild: launch.gameBuild, started: beginning, playable: playable, ended: at, outcome: outcome, lastSave: saves.last, playedWith: playedWith)
                if await settle(record, activity: activity), !saves.unrecorded {
                    await forget(id, runtime: launch.runtime)
                    await parts.saves.sendWaiting(of: title)
                }
            }
        }
        started.finish()
        if running?.summary.id == id {
            running = nil
            await presence.publish(nil)
        }
    }

    private func reportModsNotStarted(by connection: any EngineSession, of title: TitleID) -> Task<Void, Never> {
        let id = connection.id, grace = parts.modStartGrace
        return Task { [hub] in
            guard (try? await Task.sleep(for: grace)) != nil else { return }
            let mods = await connection.modsNotStarted()
            if !mods.isEmpty, !Task.isCancelled { hub.send(.modsNotStarted(id, title, mods)) }
        }
    }

    private func followSeats(of room: RoomRef, in session: SessionID) -> Task<Void, Never>? {
        guard let rooms = parts.rooms else { return nil }
        let changes = rooms.changes()
        return Task { [weak self] in
            await self?.meet(room, in: session)
            for await change in changes where change == .state(room) {
                await self?.meet(room, in: session)
            }
        }
    }

    private func meet(_ room: RoomRef, in session: SessionID) async {
        guard let state = await parts.rooms?.state(of: room), case .friends = state.kind else { return }
        var people = Set(state.seats.seats.filter { state.playing.contains($0.number) && $0.device != device.id }.map(\.person))
        if let identity { people.remove(identity) }
        companions[session, default: []].formUnion(people)
    }

    private nonisolated func forwardOverlayRequests(of connection: any EngineSession) -> Task<Void, Never> {
        let requests = connection.overlayRequests()
        let id = connection.id
        return Task { [hub] in
            for await _ in requests { hub.send(.overlayRequested(id)) }
        }
    }

    @discardableResult
    private func settle(_ record: PlayRecord, activity: FriendActivity?) async -> Bool {
        let inserted = await LaunchPreparation.log.attempt("record session=\(record.session.rawValue)") {
            try await database.write { db in
                guard try PlayTables.insert(record, in: db) else { return false }
                try PlayTables.outbox.write(record, in: db)
                if let activity { try PlayTables.outbox.write(activity, in: db) }
                return true
            }
        }
        let wasRunning = running?.summary.id == record.session
        if wasRunning {
            running = nil
            await presence.publish(nil)
        }
        if inserted == true { await recordSync.send() }
        if inserted ?? wasRunning { hub.send(.ended(record)) }
        return inserted != nil
    }
}

extension SessionOutcome {
    var logName: String {
        switch self {
        case .exited: "exited"
        case .crashed(let reason): "crashed(\(reason?.code ?? "-"))"
        case .gpuReclaimed: "gpu-reclaimed"
        case .launchFailed(let reason): "launch-failed(\(reason.code))"
        case .killed: "killed"
        }
    }
}
