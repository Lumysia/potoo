import PotooInterface

/// The place in a room of a game that reaches it through a `GameLAN`.
package struct GameLANRoom: GameAppRoom {
    package let lan: GameLAN
    private let socket: GameLANSocket?

    /// For an engine inside the app, which attaches itself.
    package init(inApp room: GameRoom) {
        lan = GameLAN(address: room.lan.address)
        socket = nil
    }

    /// For a game in a process of its own, which finds the socket at `GameLANSocket.path(for:)`.
    package init(_ room: GameRoom) throws(Reason) {
        lan = GameLAN(address: room.lan.address)
        socket = try GameLANSocket(lan, at: GameLANSocket.path(for: room.session))
    }

    package var port: any LANPort { lan }

    package func end() {
        socket?.end()
        lan.end()
    }
}
