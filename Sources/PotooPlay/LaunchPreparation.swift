import Foundation
import PotooInterface

/// Everything a launch settles before the engine starts: install, room, saves, settings and
/// overlays. Each step's "can't" is the reason its owner gives, so every entry point fails the
/// same way.
struct LaunchPreparation: Sendable {
    var plan: SessionPlan
    var runtime: any EngineRuntime
    var room: RoomID?
    var gameName: String
    var firstLaunch: Bool
    var clean: Bool

    static func prepare(_ request: LaunchRequest, on device: DeviceInfo, parts: PlaySessionsModule.Parts, decisions: any LaunchDecisions, history: [PlayRecord], playingElsewhere: Bool = false) async throws(Reason) -> LaunchPreparation {
        if case .unavailable(let reason) = await parts.installer.launchAvailability(of: request.title) { throw reason }
        let install = await parts.installer.state(of: request.title)
        guard let build = install.current else { throw .notInstalled }
        let runtime = try parts.engines.runtime(for: build)
        let mods = await parts.library.choice(for: request.title)?.mods ?? []
        let compatibility = build.compatibility(gameplayMods: Self.gameplayDigest(of: mods))
        if case .pass(let pass) = request.room {
            if let rooms = parts.rooms, case .unavailable(let reason) = await rooms.availability(of: pass) { throw reason }
            if pass.compatibility != compatibility { throw Reason.buildMismatch.with(["needed": pass.compatibility.gameBuild.rawValue]) }
        }
        if playingElsewhere, !(await decisions.proceed(despite: .playingElsewhere)) { throw .cancelled }

        let expected = history.first { $0.lastSave?.slot == request.userSlot }?.lastSave?.digest
        let (choice, against) = try await Self.saveChoice(for: request, expected: expected, saves: parts.saves, decisions: decisions)
        let saves = try await parts.saves.plan(request.title, slot: request.userSlot, choice: choice, against: against, firstLaunch: install.awaitingFirstLaunch)
        let settings = await parts.settings.resolve(for: request.title, delivery: .engine, session: [:])
        let overlays = try await parts.overlays.overlays(for: request.title, build: build.artifact.gameBuild)

        var online: OnlineParameters?
        if let entry = request.room, let rooms = parts.rooms {
            let seat = SeatRequest(userSlot: request.userSlot, accounts: try await runtime.onlineAccounts(of: request.title, slot: request.userSlot), compatibility: compatibility)
            online = try await rooms.enter(entry, as: seat)
        }
        return LaunchPreparation(
            plan: SessionPlan(build: build, userSlot: request.userSlot, settings: settings, saves: saves, overlays: overlays, online: online),
            runtime: runtime,
            room: online?.seats.room,
            gameName: await parts.library.item(request.title)?.entry.name ?? request.title.rawValue,
            firstLaunch: install.awaitingFirstLaunch,
            clean: mods.isEmpty && !overlays.contains { $0.role == .cheats }
        )
    }

    private static func saveChoice(for request: LaunchRequest, expected: Digest?, saves: any Saves, decisions: any LaunchDecisions) async throws(Reason) -> (SaveChoice, Digest?) {
        switch try await saves.check(request.title, slot: request.userSlot, expected: expected) {
        case .ready(let choice, let against):
            return (choice, against)
        case .ask(let question):
            guard let answer = await decisions.answer(question) else { throw .cancelled }
            let against: Digest? = switch question {
            case .conflict(_, let cloud), .cloudUnknown(_, let cloud): cloud.digest
            case .cloudBehind(_, let cloud): cloud?.digest
            case .cloudUnavailable: nil
            }
            return (answer, against)
        }
    }

    private static func gameplayDigest(of mods: [ModSelection]) -> Digest? {
        guard !mods.isEmpty else { return nil }
        let joined = mods.flatMap(\.files).map(\.rawValue).joined(separator: ",")
        return Digest(joined)
    }
}
