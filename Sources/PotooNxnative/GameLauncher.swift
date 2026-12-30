import Foundation
import PotooInterface

/// A game that was started, in a process of its own or inside the app.
package protocol RunningGame: Sendable {
    var pid: Int32 { get }
    func isRunning() -> Bool
    func stop(asking: Bool) async
    func overlay(_ state: OverlayState) async
    func bringForward() async -> Bool
    func overlayRequests() -> AsyncStream<Void>
}

/// How a device runs the games of an engine.
package protocol GameLauncher: Sendable {
    /// Returns once the game runs. It holds `alive` as long as the game does, and calls `exited` once after that.
    /// `leaving` is for a game inside the app: the player leaves it, and nothing may run after `leaving` returns.
    func start(_ launch: GameLaunch, alive: AliveLock, leaving: @escaping @Sendable () async -> Void, exited: @escaping @Sendable (ExitRecord) -> Void) async throws(Reason) -> any RunningGame
    /// The game another call of `start` left running, here or in the program that keeps it.
    func running(_ pid: Int32, alive: AliveLock) -> (any RunningGame)?
}
