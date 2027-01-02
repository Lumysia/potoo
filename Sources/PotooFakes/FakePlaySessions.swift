import Foundation
import PotooInterface

public actor FakePlaySessions: PlaySessions {
    private let world: FakeWorld
    private let person: PersonRef
    private let device: DeviceInfo
    private let library: any GameLibrary
    private let installer: any Installer
    private let saves: any Saves
    private let settings: any SettingsStore
    private let overlays: any LaunchOverlays
    private let engines: EngineRegistry
    private let rooms: (any Rooms)?
    private var active: ActiveSession?
    private var activeSession: (any EngineSession)?
    private var settled: Set<SessionID> = []
    private var starting = false
    private var leavesSound = false
    private var watchers: [SessionID: Task<Void, Never>] = [:]
    private let hub = EventHub<SessionChange>()
    private let slot: UserSlot

    public init(world: FakeWorld, person: PersonRef, device: DeviceInfo, library: any GameLibrary, installer: any Installer, saves: any Saves, settings: any SettingsStore, overlays: any LaunchOverlays, engines: EngineRegistry, rooms: (any Rooms)?, slot: UserSlot = .primary) {
        self.world = world
        self.slot = slot
        self.person = person
        self.device = device
        self.library = library
        self.installer = installer
        self.saves = saves
        self.settings = settings
        self.overlays = overlays
        self.engines = engines
        self.rooms = rooms
    }

    public func start(_ request: LaunchRequest, decisions: any LaunchDecisions) async throws(Reason) -> SessionID {
        guard active == nil, !starting else { throw .busy }
        starting = true
        defer { starting = false }
        if case .unavailable(let reason) = await installer.launchAvailability(of: request.title) { throw reason }
        let install = await installer.state(of: request.title)
        guard let build = install.current else { throw .notInstalled }
        let runtime = try engines.runtime(for: build)
        let compatibility = try await self.compatibility(of: request.title)
        if let room = request.room { _ = try await self.online(in: room, with: compatibility) }
        let elsewhere = await world.statuses(PlayingStatus.self).contains { $0.person == person && $0.device != device.id && $0.status.title == request.title }
        if elsewhere, !(await decisions.proceed(despite: .playingElsewhere)) { throw .cancelled }

        let firstLaunch = install.awaitingFirstLaunch
        let savePlan = try await planSaves(request, decisions: decisions)
        let resolved = await settings.resolve(for: request.title, delivery: .engine, session: [:])
        let laid = try await overlays.overlays(for: request.title, build: build.artifact.gameBuild)

        var online: OnlineParameters?
        let room = request.room
        if let room { online = try await self.online(in: room, with: compatibility) }

        let policy = await saves.policy(of: request.title)
        let plan = SessionPlan(build: build, userSlot: slot, settings: resolved, saves: savePlan, overlays: laid, online: online, onlineIdentity: person, offline: request.offline, userIDPolicy: policy.userIDs, consoleUser: policy.consoleUser)
        let session = try await runtime.start(plan)
        let name = await library.item(request.title)?.entry.name.resolved() ?? request.title.rawValue
        active = ActiveSession(id: plan.id, title: request.title, started: Date(), room: room, capabilities: await runtime.capabilities(of: build, on: device))
        activeSession = session
        if leavesSound { try? await session.send(.leaveSound(true)) }
        let started = AsyncStream<Void>.makeStream()
        watchers[plan.id] = Task {
            await self.watch(session, plan: plan, name: name, firstLaunch: firstLaunch, started: started.continuation)
        }
        if let room, let rooms {
            do throws(Reason) {
                try await rooms.attach(session, to: room)
            } catch {
                try await session.send(.stop)
                await waitUntilSettled(plan.id)
                throw error
            }
        }
        for await _ in started.stream { break }
        return plan.id
    }

    private func online(in room: RoomRef, with compatibility: RoomCompatibility) async throws(Reason) -> OnlineParameters {
        guard let rooms else { throw .roomClosed }
        return try await rooms.online(in: room, with: compatibility)
    }

    public func seat(for title: TitleID, in kind: RoomState.Kind) async throws(Reason) -> SeatRequest {
        guard let build = await installer.state(of: title).current else { throw .notInstalled }
        return SeatRequest(title: title, userSlot: slot, account: await (try engines.runtime(for: build)).onlineAccount(for: kind == .public ? .random() : person), name: person.rawValue, compatibility: try await compatibility(of: title))
    }

    public func compatibility(of title: TitleID) async throws(Reason) -> RoomCompatibility {
        guard let build = await installer.state(of: title).current else { throw .notInstalled }
        let mods = await library.choice(for: title)?.mods ?? []
        return build.compatibility(gameplayMods: try mods.gameplayDigest(), sharedPlay: await (try engines.runtime(for: build)).sharedPlay(of: build))
    }

    private func planSaves(_ request: LaunchRequest, decisions: any LaunchDecisions) async throws(Reason) -> SavePlan {
        let history = await records(of: request.title)
        let parts = await saves.parts(of: request.title, for: slot)
        var attempts = 0
        while true {
            attempts += 1
            var decided: [SavePart: SaveDecision] = [:]
            for part in parts where decided[.player(slot)]?.choice != .offline {
                switch try await saves.check(request.title, part: part, expected: history.newestSave(part.kind, ofGameKeeping: Set(parts.map(\.kind)))) {
                case .ready(let ready):
                    decided[part] = ready
                case .ask(let question):
                    guard let answer = await decisions.answer(question, about: part.kind) else { throw .cancelled }
                    decided[part] = question.decision(answer)
                }
            }
            do throws(Reason) {
                return try await saves.plan(request.title, playing: slot, decisions: decided)
            } catch where error.code == Reason.cloudChanged.code && attempts < 2 {
                continue
            }
        }
    }

    public func play(_ title: TitleID) async -> PlayAction {
        let launch = await installer.launchAvailability(of: title)
        guard let build = await installer.state(of: title).current, let runtime = try? engines.runtime(for: build) else {
            return PlayAction.decide(title, launch: launch, capabilities: [], onlineIdentity: person)
        }
        let modWantsLAN = (try? await overlays.overlays(for: title, build: build.artifact.gameBuild))?.contains { $0.needs?.wantsLAN == true } ?? false
        return PlayAction.decide(title, launch: launch, capabilities: await runtime.capabilities(of: build, on: device), services: await runtime.onlineServices(of: build), modWantsLAN: modWantsLAN, onlineIdentity: person)
    }

    public func liveSettings() async -> Set<SettingID> {
        await activeSession?.liveSettings() ?? []
    }

    public func valueSearch() async -> (any ValueSearch)? {
        await activeSession?.valueSearch()
    }

    public func cheatsChanged(of title: TitleID) async {
        guard let active, active.title == title else { return }
        try? await activeSession?.send(.cheatsChanged)
    }

    public func applyLive(_ value: SettingValue, to setting: SettingID) async throws(Reason) {
        guard let activeSession else { throw .sessionEnded }
        try await activeSession.send(.setting(setting, value))
    }

    public func showOverlay(_ shown: Bool) async {
        guard let active, let activeSession else { return }
        try? await activeSession.send(.overlay(shown ? .shown(over: active) : .hidden))
    }

    public func bringForward() async throws(Reason) {
        guard let activeSession else { throw .sessionEnded }
        try await activeSession.send(.bringForward)
    }

    public func takeScreenshot() async throws(Reason) {
        guard let activeSession else { throw .sessionEnded }
        try await activeSession.send(.screenshot)
    }

    public func leaveSound(toCall: Bool) async -> Bool {
        leavesSound = toCall
        guard let activeSession else { return true }
        let isDone = (try? await activeSession.send(.leaveSound(toCall))) != nil
        if !isDone { leavesSound = false }
        return isDone
    }

    public func checkSharing() async throws(Reason) {
        guard let activeSession else { throw .sessionEnded }
        try await activeSession.checkSharing()
    }

    public func share(with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason) {
        guard let activeSession else { throw .sessionEnded }
        try await activeSession.share(with: tap, at: size)
    }

    public func guest(_ number: Int, holds pad: PadState?) async throws(Reason) {
        guard let activeSession else { throw .sessionEnded }
        try await activeSession.send(.guest(number, pad))
    }

    public func scanAmiibo(_ file: URL) async throws(Reason) {
        guard let activeSession else { throw .sessionEnded }
        try await activeSession.send(.scanAmiibo(file))
    }

    public func stop() async {
        try? await activeSession?.send(.stop)
    }

    public func requestOverlay() async {
        await (activeSession as? FakeEngineSession)?.requestOverlay()
    }

    public func current() async -> ActiveSession? {
        active
    }

    public func waitUntilSettled(_ session: SessionID) async {
        _ = await watchers[session]?.valueUnlessCancelled()
    }

    public func records(of title: TitleID?) async -> [PlayRecord] {
        await world.records(PlayRecord.self, of: person).filter { title == nil || $0.title == title }.sorted { $0.ended > $1.ended }
    }

    public func playTime(of title: TitleID) async -> Duration {
        await records(of: title).playTime
    }

    public func importRecords(_ records: [PlayRecord]) async throws(Reason) -> Int {
        var known = Set(await world.records(PlayRecord.self, of: person).map(\.session))
        var added = 0
        for record in records where known.insert(record.session).inserted {
            try await world.write(record, for: person)
            added += 1
        }
        return added
    }

    public func settleUnfinished() async {
        for engine in engines.all {
            for evidence in await engine.runtime.unsettledSessions() {
                let outcome = evidence.outcome ?? .killed
                let record = PlayRecord(session: evidence.session, title: evidence.title, device: device.id, gameBuild: evidence.gameBuild, started: evidence.started, playable: evidence.playable, ended: evidence.ended ?? evidence.lastEvidence, outcome: outcome, lastSave: evidence.commits.last)
                await settle(record)
                if evidence.playable == nil, outcome.failedToRun {
                    await installer.firstLaunchEnded(evidence.title, request: evidence.buildRequest, playable: false)
                }
                await engine.runtime.forget(evidence.session)
            }
        }
        try? await world.setStatus(nil as PlayingStatus?, of: device.id, person: person)
    }

    public nonisolated func changes() -> AsyncStream<SessionChange> {
        hub.subscribe()
    }

    private func watch(_ session: any EngineSession, plan: SessionPlan, name: String, firstLaunch: Bool, started: AsyncStream<Void>.Continuation) async {
        var playable: Date?
        var lastSave: SaveCommit?
        var held: [SaveCommit] = []
        var unrecorded = false
        var beginning = Date()
        let requests = forwardOverlayRequests(of: session)
        defer { requests.cancel() }
        for await event in session.events() {
            switch event {
            case .started(let at):
                beginning = at
                hub.send(.started(plan.id))
                started.finish()
            case .playable(let at):
                playable = at
                active?.playable = at
                try? await world.setStatus(PlayingStatus(title: plan.build.title, gameName: name, since: at), of: device.id, person: person)
                if await settings.value(of: ActivityKind.startedPlaying.setting, for: nil)?.value != .bool(false) {
                    try? await world.write(FriendActivity(id: "play/\(plan.id)", kind: .startedPlaying, title: plan.build.title, gameName: name, at: at), for: person)
                }
                if firstLaunch { await installer.firstLaunchEnded(plan.build.title, request: plan.build.request, playable: true) }
                hub.send(.playable(plan.id))
                for commit in held where !unrecorded {
                    unrecorded = await !record(commit, plan: plan)
                }
                lastSave = held.last ?? lastSave
                held = []
            case .saveCommitted(let commit):
                if playable == nil {
                    held.append(commit)
                } else {
                    lastSave = commit
                    if !unrecorded { unrecorded = await !record(commit, plan: plan) }
                }
            case .ended(let outcome, let at):
                started.finish()
                if firstLaunch, playable == nil, outcome.failedToRun { await installer.firstLaunchEnded(plan.build.title, request: plan.build.request, playable: false) }
                await settle(PlayRecord(session: plan.id, title: plan.build.title, device: device.id, gameBuild: plan.build.artifact.gameBuild, started: beginning, playable: playable, ended: at, outcome: outcome, lastSave: lastSave))
                if !unrecorded { try? await engines.runtime(for: plan.build).forget(plan.id) }
            }
        }
        started.finish()
        if active?.id == plan.id {
            active = nil
            activeSession = nil
            try? await world.setStatus(nil as PlayingStatus?, of: device.id, person: person)
        }
    }

    private func forwardOverlayRequests(of session: any EngineSession) -> Task<Void, Never> {
        let requests = session.overlayRequests()
        let hub = hub
        let id = session.id
        return Task {
            for await _ in requests { hub.send(.overlayRequested(id)) }
        }
    }

    private func record(_ commit: SaveCommit, plan: SessionPlan) async -> Bool {
        do throws(Reason) {
            try await saves.committed(plan.build.title, commit, session: plan.id, gameBuild: plan.build.artifact.gameBuild)
            return true
        } catch {
            return false
        }
    }

    private func settle(_ record: PlayRecord) async {
        guard settled.insert(record.session).inserted else { return }
        try? await world.write(record, for: person)
        if active?.id == record.session {
            active = nil
            activeSession = nil
        }
        try? await world.setStatus(nil as PlayingStatus?, of: device.id, person: person)
        hub.send(.ended(record))
    }
}
