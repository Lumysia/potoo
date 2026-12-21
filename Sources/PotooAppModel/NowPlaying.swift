import Foundation
import PotooInterface

/// What this device is in now: the game it runs, the room that game plays in, or the room it
/// hosts while no game runs, since a host's room stays open after its game ends. Home, Activity
/// and the room screen all read this one value.
public struct NowPlaying: Hashable, Sendable {
    public struct Room: Hashable, Sendable {
        public var id: RoomID
        public var isHost: Bool
        /// How many the room holds; nil where this device doesn't know, as in a room it joined.
        public var capacity: Int?
        /// The seats of everyone in the room but this device, in seat order.
        public var others: [Seat]

        /// Everyone in the room, this device included.
        public var players: Int { others.count + 1 }
    }

    public var title: TitleID
    /// When the game started on this device; nil while only a hosted room is open.
    public var since: Date?
    public var room: Room?

    public var isRunning: Bool { since != nil }

    /// The session's room is the one that counts while a game runs; with none running, the open
    /// room this device hosts.
    public static func make(session: ActiveSession?, room: RoomState?) -> NowPlaying? {
        let open = room.flatMap { $0.isClosed ? nil : $0 }
        if let session {
            let joined = open.flatMap { $0.id == session.room ? $0 : nil }
            return NowPlaying(title: session.title, since: session.started, room: joined.map(Room.init))
        }
        guard let open, open.isHost else { return nil }
        return NowPlaying(title: open.spec.title, since: nil, room: Room(open))
    }
}

extension NowPlaying.Room {
    init(_ state: RoomState) {
        let seats = state.seats.seats.sorted { $0.number < $1.number }
        self.init(id: state.id, isHost: state.isHost, capacity: state.spec.capacity > 0 ? state.spec.capacity : nil, others: seats.filter { $0.number != state.seat })
    }
}
