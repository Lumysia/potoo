import Foundation
import PotooInterface

/// A game that was started, in a process of its own or inside the app.
package protocol RunningGame: Sendable {
    var pid: Int32 { get }
    func isRunning() -> Bool
    func stop(asking: Bool) async
    func overlay(_ state: OverlayState) async
    /// A call takes the app's audio session, or has given it back. A game of its own process has its own.
    func leaveSound(_ isLeft: Bool) async
    func bringForward() async -> Bool
    /// `EngineCommand.guest` for this game.
    func guest(_ number: Int, holds pad: PadState?) async throws(Reason)
    func overlayRequests() -> AsyncStream<Void>
    /// `EngineSession.checkSharing` and `share` for this game.
    func checkSharing() async throws(Reason)
    func share(with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason)
}

extension RunningGame {
    package func checkSharing() async throws(Reason) { throw .unsupported.with(["command": "share"]) }

    package func share(with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason) { throw .unsupported.with(["command": "share"]) }

    package func guest(_ number: Int, holds pad: PadState?) async throws(Reason) { throw .unsupported.with(["command": "guest"]) }

    package func leaveSound(_ isLeft: Bool) async {}
}

/// How a device runs the games of an engine.
package protocol GameLauncher: Sendable {
    /// Returns once the game runs. It holds `alive` as long as the game does, and calls `exited` once after that.
    /// `leaving` is for a game inside the app: the player leaves it, and nothing may run after `leaving` returns.
    func start(_ launch: GameLaunch, alive: AliveLock, leaving: @escaping @Sendable () async -> Void, exited: @escaping @Sendable (ExitRecord) -> Void) async throws(Reason) -> any RunningGame
    /// The game another call of `start` left running, here or in the program that keeps it.
    func running(_ pid: Int32, alive: AliveLock) -> (any RunningGame)?
}
