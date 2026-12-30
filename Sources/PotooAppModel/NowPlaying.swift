import Foundation
import PotooInterface

nonisolated public struct NowPlaying: Hashable, Sendable {
    public struct Room: Hashable, Sendable {
        public var id: RoomRef
        public var host: PersonRef
        public var gameName: String
        public var isHost: Bool
        public var capacity: Int?
        public var others: [Seat]
        /// Join requests waiting for this device's answer.
        public var waiting: Set<UUID> = []

        public var players: Int { others.count + 1 }
    }

    public var title: TitleID
    public var since: Date?
    public var room: Room?
    public var isStarting = false

    public var isRunning: Bool { since != nil }

    public static func make(session: ActiveSession?, room: RoomState?) -> NowPlaying? {
        let open = room.flatMap { $0.isClosed ? nil : $0 }
        if let session {
            let joined = open.flatMap { $0.id == session.room ? $0 : nil }
            return NowPlaying(title: session.title, since: session.started, room: joined.map(Room.init), isStarting: session.playable == nil)
        }
        guard let open else { return nil }
        return NowPlaying(title: open.ownTitle, since: nil, room: Room(open))
    }
}

nonisolated extension NowPlaying.Room {
    init(_ state: RoomState) {
        let seats = state.seats.seats.sorted { $0.number < $1.number }
        self.init(id: state.id, host: state.host, gameName: state.gameName, isHost: state.isHost, capacity: state.capacity, others: seats.filter { $0.number != state.seat }, waiting: Set(state.hosting?.requests.map(\.id) ?? []))
    }
}
