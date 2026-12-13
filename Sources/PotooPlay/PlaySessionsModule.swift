import struct BurrowCore.AppData
import struct BurrowCore.GrowingSet
import struct BurrowCore.PeerDevice
import Foundation
import GRDB
import PotooBurrow
import PotooInterface

/// Play sessions on this device: the one launch path every entry point takes, play records and
/// play time from every device of the person, and settling each session exactly once, also
/// after the system killed it.
public actor PlaySessionsModule: PlaySessions {
    /// The modules a launch goes through.
    public struct Parts: Sendable {
        public var library: any GameLibrary
        public var installer: any Installer
        public var saves: any Saves
        public var settings: any SettingsStore
        public var overlays: any LaunchOverlays
        public var engines: EngineRegistry
        public var rooms: (any Rooms)?

        public init(library: any GameLibrary, installer: any Installer, saves: any Saves, settings: any SettingsStore, overlays: any LaunchOverlays, engines: EngineRegistry, rooms: (any Rooms)?) {
            self.library = library
            self.installer = installer
            self.saves = saves
            self.settings = settings
            self.overlays = overlays
            self.engines = engines
            self.rooms = rooms
        }
    }

    private struct Running {
        var summary: ActiveSession
        var connection: any EngineSession
    }

    private let database: any DatabaseWriter
    private let device: DeviceInfo
    private let parts: Parts
    private var running: Running?
    private var starting = false
    private var watchers: [SessionID: Task<Void, Never>] = [:]
    private var startedSignals: [SessionID: AsyncStream<Void>] = [:]
    private var burrow: AppData?
    private var identity: PersonID?
    private var inbound: Task<Void, Never>?
    let presence = PlayingPresence()
    private let hub = EventHub<SessionChange>()

    public init(database: any DatabaseWriter, device: DeviceInfo, parts: Parts) throws(Reason) {
        self.database = database
        self.device = device
        self.parts = parts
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
        let elsewhere = await presence.playingElsewhere(request.title)
        let launch = try await LaunchPreparation.prepare(request, on: device, parts: parts, decisions: decisions, history: await records(of: request.title), onlineIdentity: identity, playingElsewhere: elsewhere)
        let plan = launch.plan
        let followed = launch.followed
        let connection: any EngineSession
        do throws(Reason) {
            connection = try await followed.runtime.start(plan)
            if let room = followed.room, let rooms = parts.rooms { try await rooms.attach(connection, to: room) }
        } catch {
            if let room = followed.room { await parts.rooms?.leave(room) }
            throw error
        }
        follow(connection, followed, summary: ActiveSession(id: plan.id, title: request.title, started: Date(), room: followed.room))
        if let started = startedSignals.removeValue(forKey: plan.id) {
            for await _ in started { break }
        }
        return plan.id
    }

    public func play(_ title: TitleID) async -> PlayAction {
        let launch = await parts.installer.launchAvailability(of: title)
        var capabilities: Set<Capability> = []
        if let build = await parts.installer.state(of: title).current, let runtime = try? parts.engines.runtime(for: build) {
            capabilities = await runtime.capabilities(of: build, on: device)
        }
        return PlayAction.decide(title, launch: launch, capabilities: capabilities, onlineIdentity: identity)
    }

    public func stop() async {
        try? await running?.connection.send(.stop)
    }

    public func current() async -> ActiveSession? {
        running?.summary
    }

    /// Waits until every event of a session has been handled.
    public func waitUntilSettled(_ session: SessionID) async {
        await watchers[session]?.value
    }

    public func records(of title: TitleID?) async -> [PlayRecord] {
        (try? await database.read { db in try PlayTables.records(of: title, in: db) }) ?? []
    }

    public func playTime(of title: TitleID) async -> Duration {
        await records(of: title).playTime
    }

    public func settleUnfinished() async {
        await presence.publish(nil)
        await adoptRunning()
        for engine in parts.engines.all {
            for evidence in await engine.runtime.unsettledSessions() {
                let followed = await Followed.adopting(evidence, runtime: engine.runtime, parts: parts)
                for commit in evidence.commits {
                    await parts.saves.committed(evidence.title, commit, gameBuild: evidence.gameBuild, clean: followed.clean)
                }
                let outcome = evidence.outcome ?? .killed
                if followed.firstLaunch, evidence.playable == nil, outcome.failedToStart {
                    await parts.installer.firstLaunchEnded(evidence.title, request: evidence.buildRequest, playable: false)
                }
                let record = PlayRecord(session: evidence.session, title: evidence.title, device: device.id, gameBuild: evidence.gameBuild, started: evidence.started, playable: evidence.playable, ended: evidence.ended ?? evidence.lastEvidence, outcome: outcome, lastSave: evidence.commits.last)
                if await settle(record, activity: nil) {
                    await engine.runtime.forget(evidence.session)
                }
            }
        }
    }

    public nonisolated func changes() -> AsyncStream<SessionChange> {
        hub.subscribe()
    }

    /// Starts syncing play records and friend activity through Burrow, hands over what waited,
    /// takes in the records of the person's other devices, and publishes "playing" as `me`.
    public func attach(_ data: AppData, as me: PeerDevice) async {
        burrow = data
        identity = PersonID(me.person.description)
        await presence.attach(data, as: me)
        inbound?.cancel()
        let kind = GrowingSet<PlayRecord>(PlayRecord.self)
        inbound = Task { [weak self] in
            for await records in data.changes(in: kind) {
                await self?.receive(records)
            }
        }
        await pump()
        if let current = try? await data.elements(in: kind) {
            await receive(current)
        }
    }

    private func receive(_ records: Set<PlayRecord>) async {
        _ = try? await database.write { db in
            for record in records { _ = try PlayTables.insert(record, in: db) }
        }
    }

    private func pump() async {
        guard let burrow else { return }
        try? await PlayTables.outbox.pump(database, to: burrow)
    }

    private func follow(_ connection: any EngineSession, _ followed: Followed, summary: ActiveSession) {
        running = Running(summary: summary, connection: connection)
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
                let followed = await Followed.adopting(evidence, runtime: engine.runtime, parts: parts)
                for commit in evidence.commits {
                    await parts.saves.committed(evidence.title, commit, gameBuild: evidence.gameBuild, clean: followed.clean)
                }
                follow(found.session, followed, summary: ActiveSession(id: evidence.session, title: evidence.title, started: evidence.started, playable: evidence.playable))
                startedSignals[evidence.session] = nil
            }
        }
    }

    private func watch(_ connection: any EngineSession, _ launch: Followed, started: AsyncStream<Void>.Continuation) async {
        let id = launch.id
        let title = launch.title
        var playable: Date?
        var lastSave = launch.lastSave
        var beginning = Date()
        var activity: FriendActivity?
        for await event in connection.events() {
            switch event {
            case .started(let at):
                beginning = at
                hub.send(.started(id))
                started.finish()
            case .playable(let at):
                playable = at
                running?.summary.playable = at
                await presence.publish(PlayingStatus(title: title, gameName: launch.gameName, since: at, room: await roomStatus(launch.room)))
                if await parts.settings.value(of: ActivityKind.startedPlaying.setting, for: nil)?.value != .bool(false) {
                    activity = FriendActivity(id: "play/\(id)", kind: .startedPlaying, title: title, gameName: launch.gameName, at: at)
                }
                if launch.firstLaunch, let request = launch.request { await parts.installer.firstLaunchEnded(title, request: request, playable: true) }
                hub.send(.playable(id))
            case .saveCommitted(let commit):
                lastSave = commit
                await parts.saves.committed(title, commit, gameBuild: launch.gameBuild, clean: launch.clean)
            case .packet:
                break
            case .ended(let outcome, let at):
                started.finish()
                if launch.firstLaunch, playable == nil, outcome.failedToStart, let request = launch.request { await parts.installer.firstLaunchEnded(title, request: request, playable: false) }
                let record = PlayRecord(session: id, title: title, device: device.id, gameBuild: launch.gameBuild, started: beginning, playable: playable, ended: at, outcome: outcome, lastSave: lastSave)
                if await settle(record, activity: activity) {
                    await launch.runtime.forget(id)
                }
            }
        }
        started.finish()
        if running?.summary.id == id {
            running = nil
            await presence.publish(nil)
        }
    }

    private func roomStatus(_ room: RoomID?) async -> PlayingStatus.Room? {
        guard let room, let rooms = parts.rooms, let state = await rooms.state(of: room) else { return nil }
        return PlayingStatus.Room(id: room, compatibility: state.spec.compatibility, players: state.seats.seats.count, capacity: state.spec.capacity)
    }

    @discardableResult
    private func settle(_ record: PlayRecord, activity: FriendActivity?) async -> Bool {
        let inserted: Bool
        do {
            inserted = try await database.write { db in
                guard try PlayTables.insert(record, in: db) else { return false }
                try PlayTables.outbox.write(record, in: db)
                if let activity { try PlayTables.outbox.write(activity, in: db) }
                return true
            }
        } catch {
            return false
        }
        if running?.summary.id == record.session {
            running = nil
            await presence.publish(nil)
        }
        guard inserted else { return true }
        await pump()
        hub.send(.ended(record))
        return true
    }
}

extension SessionOutcome {
    /// A failure before the first frame: the build didn't prove it can run. Quitting during
    /// preparation, or the system ending the app, says nothing about the build.
    var failedToStart: Bool {
        switch self {
        case .launchFailed, .crashed, .gpuReclaimed: true
        case .exited, .killed: false
        }
    }
}
