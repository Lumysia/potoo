import struct BurrowCore.StatusKind
import Foundation
import PotooBurrow
import PotooInterface

extension RoomsModule {
    static let roomStatus = StatusKind<RoomStatus>(RoomStatus.self)
    static let roomTicket = StatusKind<RoomTicketStatus>(RoomTicketStatus.self)

    /// The all-friends room this device hosts, as friends should see it; the one opened last
    /// when there are several.
    func hostedEntry() -> Entry? {
        rooms.values
            .filter { $0.state.isHost && $0.state.kind == .friends(.allFriends) && !$0.state.isClosed }
            .max { $0.opened < $1.opened }
    }

    static func status(of entry: Entry) -> RoomStatus {
        RoomStatus(
            room: entry.state.id, title: entry.state.spec.title, gameName: entry.state.spec.gameName, compatibility: entry.state.spec.compatibility,
            phase: entry.sessions.isEmpty ? .waiting : .playing, players: entry.state.seats.seats.count, capacity: entry.state.spec.capacity, since: entry.opened
        )
    }

    static func ticket(of entry: Entry) -> RoomTicketStatus? {
        entry.state.pass.map { RoomTicketStatus(room: entry.state.id, ticket: $0.ticket) }
    }

    /// Publishes the hosted room's status and ticket, or withdraws them, and keeps them fresh
    /// while the room is open.
    func showRoom() async {
        guard let shownRoom, let shownTicket else { return }
        let entry = hostedEntry()
        let status = entry.map(Self.status(of:))
        await shownTicket.show(entry.flatMap(Self.ticket(of:)))
        guard await shownRoom.show(status) else { return }
        if let status {
            Self.log.note("status room=\(status.room.rawValue) phase=\(status.phase.rawValue) players=\(status.players) capacity=\(status.capacity)")
        } else {
            Self.log.note("status withdrawn")
        }
    }
}
