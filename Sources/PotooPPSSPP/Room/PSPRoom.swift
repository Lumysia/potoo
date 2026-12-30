import PotooGameApps
import Synchronization

/// Brings the engine inside the app and the network of its room together: the runtime joins the room before the launcher starts the game.
package final class PSPRooms: Sendable {
    private let next = Mutex<GameLAN?>(nil)

    package init() {}

    func join(_ lan: GameLAN) { next.withLock { $0 = lan } }

    func take() -> GameLAN? {
        next.withLock { lan in
            defer { lan = nil }
            return lan
        }
    }
}
