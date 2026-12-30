import Foundation
import PotooGameApps
import PotooInterface
import Synchronization

/// Brings the engine inside the app and the network of its room together: the runtime joins the room before the launcher starts the game.
package final class PSPRooms: Sendable {
    private let next = Mutex<PSPLan?>(nil)

    package init() {}

    func join(_ lan: PSPLan) { next.withLock { $0 = lan } }

    func take() -> PSPLan? {
        next.withLock { lan in
            defer { lan = nil }
            return lan
        }
    }
}

struct PSPRoom: GameAppRoom {
    let lan: PSPLan
    let socket: PSPLanSocket?

    var port: any LANPort { lan }

    func end() {
        socket?.end()
        lan.end()
    }
}
