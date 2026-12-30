#if os(iOS)
import Foundation
import PotooGameApps
import PotooInProcess
import PotooInterface
import PotooKeeping
import Synchronization
import UIKit

/// Plays PSP games inside the app.
package final class PSPGames: GameLauncher {
    /// The game that started, until its session takes it.
    private let started = Mutex<InAppGame?>(nil)

    private let rooms: PSPRooms
    private let turns: PSPEngineTurns

    package init(_ rooms: PSPRooms, turns: PSPEngineTurns = PSPEngineTurns()) {
        self.rooms = rooms
        self.turns = turns
    }

    package func start(_ launch: GameLaunch, alive: AliveLock, leaving: @escaping @Sendable () async -> Void, exited: @escaping @Sendable (ExitRecord) -> Void) async throws(Reason) -> any RunningGame {
        try await FrameworkFocus.ready()
        guard let config = launch.arguments.first.flatMap({ try? String(contentsOfFile: $0, encoding: .utf8) }) else { throw Reason.unexpected.with(["missing": "config"]) }
        let lan = rooms.take()
        let engine = try PPSSPPLibrary(launch.program)
        let held = try alive.hold()
        await turns.play()
        let (game, plays) = await MainActor.run { [turns] in
            let screen = PSPScreen(engine), shared = PSPShared()
            let game = InAppGame(DeviceStage(engine: engine, screen: screen, sound: PSPSound(engine, shared: shared), shared: shared, lan: lan), log: launch.output) { exit in
                AliveLock.letGo(held)
                turns.rest()
                exited(exit)
            }
            return (game, game.start(config, on: AppFront(focus: FrameworkFocus(game: game), screen: screen), leaving: leaving))
        }
        guard plays else { throw Reason.launchFailed.with(["framework": "start"]) }
        started.withLock { $0 = game }
        return game
    }

    package func running(_ pid: Int32, alive: AliveLock) -> (any RunningGame)? {
        started.withLock { game in
            defer { game = nil }
            return game
        }
    }
}

private struct AppFront: PSPFront {
    let focus: FrameworkFocus
    let screen: PSPScreen

    var isActive: Bool { GameWindow.shared.isActive }

    func show(leaving: @escaping @Sendable () async -> Void) -> Bool {
        focus.show(screen, leaving: leaving)
        screen.view.layoutIfNeeded()
        return GameWindow.shared.isShown
    }

    func overlay(_ state: OverlayState) { focus.overlay(state) }

    func bringForward() -> Bool { GameWindow.shared.bringForward() }

    func end() { focus.end() }
}

private struct DeviceStage: PSPStage {
    let engine: PPSSPPLibrary
    let screen: PSPScreen
    let sound: PSPSound
    let shared: PSPShared
    let lan: PSPLan?

    func start(_ config: String, paused: Bool, menu: @escaping @Sendable () -> Void, told: @escaping @Sendable (PSPEvent, Int64, String) -> Void) -> Bool {
        screen.onMenu = menu
        guard engine.start(config, on: screen.picture, lan: lan, told: told) else { return false }
        pause(paused)
        sound.start()
        return true
    }

    func pause(_ paused: Bool) {
        engine.pause(paused)
        sound.pause(paused)
    }

    func restartSound() { sound.restart() }

    func holdInput(_ hold: Bool) { screen.holdInput(hold) }

    func guest(_ number: Int, holds pad: PadState?) { screen.guest(number, holds: pad) }

    var canShare: Bool { engine.canShare }

    func share(with tap: (any GameTap)?, at size: GamePictureSize) -> Bool {
        shared.tap(tap)
        return engine.share(with: shared, at: tap == nil ? nil : size)
    }

    func end() async {
        sound.stop()
        screen.rest()
        shared.tap(nil)
        _ = engine.share(with: shared, at: nil)
        let engine = engine
        await withCheckedContinuation { ended in
            DispatchQueue.global(qos: .userInitiated).async {
                engine.end()
                ended.resume()
            }
        }
    }
}
#endif
