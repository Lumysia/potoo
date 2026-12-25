import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface

extension RoomsModule {
    static let roomStatus = StatusKind<RoomStatus>(RoomStatus.self)
    static let roomTicket = StatusKind<RoomTicketStatus>(RoomTicketStatus.self)

    func hostedEntry() -> Entry? {
        rooms.values
            .filter { $0.state.isHost && $0.state.kind == .friends && !$0.state.isClosed }
            .max { ($0.host?.opened ?? .distantPast) < ($1.host?.opened ?? .distantPast) }
    }

    static func status(of entry: Entry) -> RoomStatus? {
        guard let host = entry.host, let capacity = entry.state.capacity else { return nil }
        return RoomStatus(
            room: entry.state.id, title: entry.state.title, gameName: entry.state.gameName, compatibility: entry.state.compatibility,
            phase: entry.playable.isEmpty ? .waiting : .playing, players: entry.state.seats.seats.count, capacity: capacity, since: host.opened
        )
    }

    static func ticket(of entry: Entry) -> RoomTicketStatus? {
        entry.state.hosting?.pass.map { RoomTicketStatus(room: entry.state.id, ticket: $0.ticket, status: status(of: entry)) }
    }

    func showRoom() async {
        guard let shownRoom, let shownTicket else { return }
        let entry = hostedEntry()
        let status = entry.flatMap(Self.status(of:))
        let access = entry?.state.hosting?.access
        let changedForOwn = await shownTicket.show(entry.flatMap(Self.ticket(of:)))
        let changedForFriends = await shownRoom.show(access == .allFriends ? status : nil)
        guard changedForOwn || changedForFriends else { return }
        if let status {
            Self.log.note("status room=\(status.room.rawValue) friends=\(access == .allFriends) phase=\(status.phase.rawValue) players=\(status.players) capacity=\(status.capacity)")
        } else {
            Self.log.note("status withdrawn")
        }
    }
}
