import Foundation
import PotooInterface

/// Everything a launch settles before the engine starts: install, room, saves, settings and
/// overlays. Each step's "can't" is the reason its owner gives, so every entry point fails the
/// same way.
struct LaunchPreparation: Sendable {
    var plan: SessionPlan
    var followed: Followed

    static let log = Log("launch")

    static func prepare(_ request: LaunchRequest, on device: DeviceInfo, parts: PlaySessionsModule.Parts, decisions: any LaunchDecisions, history: [PlayRecord], onlineIdentity: PersonID?, friends: [SessionFriend], ring: String?, playingElsewhere: Bool) async throws(Reason) -> LaunchPreparation {
        let started = ContinuousClock.now
        log.note("prepare title=\(request.title.rawValue) room=\(request.room?.logName ?? "none")")
        if case .unavailable(let reason) = await parts.installer.launchAvailability(of: request.title) { throw reason }
        let install = await parts.installer.state(of: request.title)
        guard let build = install.current else { throw .notInstalled }
        let runtime = try parts.engines.runtime(for: build)
        let mods = await parts.library.choice(for: request.title)?.mods ?? []
        let compatibility = build.compatibility(gameplayMods: try mods.gameplayDigest())
        if case .pass(let pass) = request.room {
            if let rooms = parts.rooms, case .unavailable(let reason) = await rooms.availability(of: pass) { throw reason }
            if let mismatch = compatibility.mismatch(with: pass.compatibility) { throw mismatch }
        }
        if playingElsewhere {
            log.note("ask warning=\(Reason.playingElsewhere.code)")
            guard await decisions.proceed(despite: .playingElsewhere) else { throw .cancelled }
        }
        let users = try await Users.of(parts, ring: ring)

        let saves = try await Self.savePlan(for: request, slot: users.slot, history: history, saves: parts.saves, decisions: decisions)
        let settings = await parts.settings.resolve(for: request.title, delivery: .engine, session: [:])
        let overlays = try await Self.overlays(for: request.title, build: build.artifact.gameBuild, from: parts.overlays, decisions: decisions)

        var online: OnlineParameters?
        if let entry = request.room, let rooms = parts.rooms {
            let seat = try await parts.seat(under: entry.playsUnder(onlineIdentity), runtime: runtime, compatibility: compatibility)
            let entering = ContinuousClock.now
            log.note("room phase=entering kind=\(entry.logName)")
            do throws(Reason) {
                online = try await rooms.enter(entry, as: seat)
            } catch {
                log.problem("room phase=failed reason=\(error.code) ms=\((ContinuousClock.now - entering).milliseconds)")
                throw error
            }
            log.note("room phase=entered room=\(online?.seats.room.rawValue ?? "-") seat=\(online?.seat ?? 0) seats=\(online?.seats.seats.count ?? 0) ms=\((ContinuousClock.now - entering).milliseconds)")
        }
        let policy = await parts.saves.policy(of: request.title)
        let plan = SessionPlan(build: build, userSlot: users.slot, users: users.users, settings: settings, saves: saves, overlays: overlays, online: online, onlineIdentity: onlineIdentity, friends: friends, offline: request.offline && request.room == nil, userIDPolicy: policy.userIDs, consoleUser: policy.consoleUser)
        let followed = Followed(
            id: plan.id, slot: users.slot, title: request.title, gameBuild: build.artifact.gameBuild, request: build.request, runtime: runtime, room: online?.seats.room,
            gameName: await parts.library.item(request.title)?.entry.name.resolved() ?? request.title.rawValue,
            firstLaunch: install.awaitingFirstLaunch
        )
        log.note("prepared session=\(plan.id.rawValue) ms=\((ContinuousClock.now - started).milliseconds)")
        return LaunchPreparation(plan: plan, followed: followed)
    }

    /// What each source lays over the game. Cheats and amiibo that can't be read are left out when
    /// the player would rather play without them than not at all.
    private static func overlays(for title: TitleID, build: GameBuildID, from sources: [any LaunchOverlays], decisions: any LaunchDecisions) async throws(Reason) -> [LaunchOverlay] {
        var overlays: [LaunchOverlay] = []
        for source in sources {
            do throws(Reason) {
                overlays += try await source.overlays(for: title, build: build)
            } catch where error.code == Reason.cheatsUnreadable.code || error.code == Reason.amiiboUnreadable.code {
                log.problem("ask warning=\(error.code) cause=\(error.details["cause"] ?? "-")")
                guard await decisions.proceed(despite: error) else { throw .cancelled }
            }
        }
        return overlays
    }

    /// Asks the saves module about each save the game keeps, lets the player answer, and plans;
    /// when the cloud changed between a question and the plan, asks once more against the new copy.
    private static func savePlan(for request: LaunchRequest, slot: UserSlot, history: [PlayRecord], saves: any Saves, decisions: any LaunchDecisions) async throws(Reason) -> SavePlan {
        let parts = await saves.parts(of: request.title, for: slot)
        let kinds = Set(parts.map(\.kind))
        var attempts = 0
        while true {
            attempts += 1
            var decided: [SavePart: SaveDecision] = [:]
            for part in parts where decided[.player(slot)]?.choice != .offline {
                let check = try await saves.check(request.title, part: part, expected: history.newestSave(part.kind, ofGameKeeping: kinds))
                decided[part] = try await decision(check, about: part.kind, decisions)
            }
            do throws(Reason) {
                return try await saves.plan(request.title, playing: slot, decisions: decided)
            } catch where error == .cloudChanged && attempts < 2 {
                continue
            }
        }
    }

    private static func decision(_ check: SaveCheck, about kind: SaveKind, _ decisions: any LaunchDecisions) async throws(Reason) -> SaveDecision {
        switch check {
        case .ready(let ready):
            return ready
        case .ask(let question):
            let asked = ContinuousClock.now
            log.note("ask save=\(question.logName) kind=\(kind.rawValue)")
            let answer = await decisions.answer(question, about: kind)
            log.note("answered save=\(answer?.rawValue ?? "none") ms=\((ContinuousClock.now - asked).milliseconds)")
            guard let answer else { throw .cancelled }
            return question.decision(answer)
        }
    }
}

/// What the play module keeps about a session it follows, whether it started it or found it
/// still running from an earlier run of the app.
struct Followed: Sendable {
    var id: SessionID
    var slot: UserSlot
    var title: TitleID
    var gameBuild: GameBuildID
    /// The build request of the installed build the session runs, when known.
    var request: BuildRequestID?
    var runtime: any EngineRuntime
    var room: RoomID?
    var gameName: String
    var firstLaunch: Bool
    /// The last save committed after the first frame before following began (an adopted
    /// session's evidence).
    var lastSave: SaveCommit?
    /// Saves committed before the first frame, which count only once it comes.
    var held: [SaveCommit] = []
    /// A save of the session couldn't be recorded; later ones wait in the evidence.
    var unrecorded = false

    /// A session found at startup, followed with what its evidence says.
    static func adopting(_ evidence: SessionEvidence, runtime: any EngineRuntime, parts: PlaySessionsModule.Parts) async throws(Reason) -> Followed {
        let install = await parts.installer.state(of: evidence.title)
        let current = install.current.flatMap { $0.request == evidence.buildRequest ? $0 : nil }
        let slot = try await parts.me()?.slot ?? .primary
        return Followed(
            id: evidence.session, slot: slot, title: evidence.title, gameBuild: evidence.gameBuild, request: evidence.buildRequest, runtime: runtime, room: nil,
            gameName: await parts.library.item(evidence.title)?.entry.name.resolved() ?? evidence.title.rawValue,
            firstLaunch: current != nil && install.awaitingFirstLaunch, lastSave: evidence.playable == nil ? nil : evidence.commits.last { $0.isProgress(of: slot) }
        )
    }
}

extension RoomEntry {
    var logName: String {
        switch self {
        case .hosting: "hosting"
        case .pass: "pass"
        case .publicRoom: "public"
        }
    }
}

extension SaveQuestion {
    var logName: String {
        switch self {
        case .fork: "fork"
        case .cloudBehind: "cloud-behind"
        case .cloudUnknown: "cloud-unknown"
        case .cloudUnavailable(let reason): "cloud-unavailable(\(reason.code))"
        }
    }
}

extension PlaySessionsModule.Parts {
    func me() async throws(Reason) -> Player? {
        try await players?.all().first { $0.id == player }
    }

    func seat(under identity: PersonID, runtime: any EngineRuntime, compatibility: RoomCompatibility) async throws(Reason) -> SeatRequest {
        guard let player = try await me() else { throw .notFound }
        return SeatRequest(userSlot: player.slot, account: await runtime.onlineAccount(for: identity), name: player.name, compatibility: compatibility)
    }
}

/// Who plays and who else the game may offer: the player's slot and every player as the game
/// sees them, by name and picture.
struct Users: Sendable {
    var slot: UserSlot
    var users: [UserSlot: SessionUser]

    static let pictureSide = PlayerPhoto.side

    static func of(_ parts: PlaySessionsModule.Parts, ring: String?) async throws(Reason) -> Users {
        guard let players = try await parts.players?.all(), let me = players.first(where: { $0.id == parts.player }) else { return Users(slot: .primary, users: [:]) }
        var users: [UserSlot: SessionUser] = [:]
        for player in players where users[player.slot] == nil {
            let picture = await Self.picture(of: player, parts, ring: ring)
            users[player.slot] = SessionUser(name: player.name, picture: picture)
        }
        return Users(slot: me.slot, users: users)
    }

    private static func picture(of player: Player, _ parts: PlaySessionsModule.Parts, ring: String?) async -> Data? {
        let plain: Data?
        if let photo = player.avatar.photo, let jpeg = parts.photos?.jpeg(of: photo) {
            plain = jpeg
        } else {
            plain = await parts.pictures?.jpeg(of: player.avatar, side: pictureSide)
        }
        guard let plain, let ring else { return plain }
        return await parts.pictures?.ringed(plain, ring: ring) ?? plain
    }
}
