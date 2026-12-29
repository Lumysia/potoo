import Foundation
import PotooInterface

struct LaunchPreparation: Sendable {
    var plan: SessionPlan
    var followed: Followed

    static let log = Log("launch")

    static func prepare(_ request: LaunchRequest, on device: DeviceInfo, parts: PlaySessionsModule.Parts, decisions: any LaunchDecisions, history: [PlayRecord], onlineIdentity: PersonRef?, friends: [SessionFriend], ring: String?, playingElsewhere: Bool) async throws(Reason) -> LaunchPreparation {
        let started = ContinuousClock.now
        log.note("prepare title=\(request.title.rawValue) room=\(request.room?.rawValue ?? "none")")
        if case .unavailable(let reason) = await parts.installer.launchAvailability(of: request.title) { throw reason }
        let install = await parts.installer.state(of: request.title)
        guard let build = install.current else { throw .notInstalled }
        let runtime = try parts.engines.runtime(for: build)
        let compatibility = try await parts.compatibility(of: build)
        if let room = request.room { _ = try await parts.online(in: room, with: compatibility) }
        if playingElsewhere {
            log.note("ask warning=\(Reason.playingElsewhere.code)")
            guard await decisions.proceed(despite: .playingElsewhere) else { throw .cancelled }
        }
        let users = try await Users.of(parts, ring: ring)

        let saves = try await Self.savePlan(for: request, slot: users.slot, history: history, saves: parts.saves, decisions: decisions)
        let settings = await parts.settings.resolve(for: request.title, delivery: .engine, session: [:])
        let overlays = try await Self.overlays(for: request.title, build: build.artifact.gameBuild, from: parts.overlays, for: await runtime.capabilities(of: build, on: device), decisions: decisions)

        var online: OnlineParameters?
        if let room = request.room {
            online = try await parts.online(in: room, with: compatibility)
            log.note("room phase=ready room=\(room.rawValue) seat=\(online?.seat ?? 0) seats=\(online?.seats.seats.count ?? 0)")
        }
        for mod in Set(overlays.filter { $0.role == .codePlugins }.map(\.entry)) {
            for part in await parts.saves.parts(of: request.title, for: users.slot) {
                try await parts.saves.keepBeforeMod(mod, of: request.title, part: part, build: build)
            }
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

    private static func overlays(for title: TitleID, build: GameBuildID, from sources: [any LaunchOverlays], for engine: Set<Capability>, decisions: any LaunchDecisions) async throws(Reason) -> [LaunchOverlay] {
        var overlays: [LaunchOverlay] = []
        for source in sources where source.capability.map(engine.contains) ?? true {
            do throws(Reason) {
                overlays += try await source.overlays(for: title, build: build)
            } catch where error.code == Reason.cheatsUnreadable.code || error.code == Reason.amiiboUnreadable.code {
                log.problem("ask warning=\(error.code) cause=\(error.details["cause"] ?? "-")")
                guard await decisions.proceed(despite: error) else { throw .cancelled }
            }
        }
        return overlays
    }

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
            } catch where error.code == Reason.saveHeldByMod.code {
                log.note("ask warning=\(error.code)")
                guard await decisions.proceed(despite: error) else { throw .cancelled }
                return try await saves.plan(request.title, playing: slot, decisions: decided.mapValues { $0.choice == .cloud ? SaveDecision(choice: .offline) : $0 })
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

struct Followed: Sendable {
    var id: SessionID
    var slot: UserSlot
    var title: TitleID
    var gameBuild: GameBuildID
    var request: BuildRequestID?
    var runtime: any EngineRuntime
    var room: RoomRef?
    var gameName: String
    var firstLaunch: Bool
    var lastSave: SaveCommit?
    var held: [SaveCommit] = []
    var unrecorded = false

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

extension SaveQuestion {
    var logName: String {
        switch self {
        case .fork: "fork"
        case .cloudBehind: "cloud-behind"
        case .cloudUnknown: "cloud-unknown"
        case .cloudDamaged: "cloud-damaged"
        case .cloudUnavailable(let reason, _): "cloud-unavailable(\(reason.code))"
        }
    }
}

extension PlaySessionsModule.Parts {
    func me() async throws(Reason) -> Player? {
        try await players?.all().first { $0.id == player }
    }

    func compatibility(of build: InstalledBuild) async throws(Reason) -> RoomCompatibility {
        let mods = await library.choice(for: build.title)?.mods ?? []
        return build.compatibility(gameplayMods: try mods.gameplayDigest(), sharedPlay: await (try engines.runtime(for: build)).sharedPlay(of: build))
    }

    func seat(for build: InstalledBuild, under identity: PersonRef) async throws(Reason) -> SeatRequest {
        guard let player = try await me() else { throw .notFound }
        let account = await (try engines.runtime(for: build)).onlineAccount(for: identity)
        return SeatRequest(title: build.title, userSlot: player.slot, account: account, name: player.name, compatibility: try await compatibility(of: build))
    }

    func online(in room: RoomRef, with compatibility: RoomCompatibility) async throws(Reason) -> OnlineParameters {
        guard let rooms else { throw .roomClosed }
        return try await rooms.online(in: room, with: compatibility)
    }
}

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
