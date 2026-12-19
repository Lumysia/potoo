import struct BurrowCore.StatusKind
import Foundation
import PotooBurrow
import PotooInterface

extension RoomsModule {
    static let statusRefresh: Duration = .seconds(25)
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

    /// Publishes the hosted room's status and ticket when either changed, or withdraws them, and
    /// keeps them fresh while the room is open.
    func showRoom() async {
        guard let data = parts?.data else { return }
        let entry = hostedEntry()
        let status = entry.map(Self.status(of:))
        let ticket = entry.flatMap(Self.ticket(of:))
        guard status != shownRoom || ticket != shownTicket else { return }
        shownRoom = status
        shownTicket = ticket
        roomKeeper?.cancel()
        roomKeeper = nil
        try? await data.publish(status, as: Self.roomStatus)
        try? await data.publish(ticket, as: Self.roomTicket)
        if let status {
            Self.log.note("status room=\(status.room.rawValue) phase=\(status.phase.rawValue) players=\(status.players) capacity=\(status.capacity)")
            roomKeeper = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.statusRefresh)
                    guard !Task.isCancelled, let current = await self?.shownRoom else { return }
                    let shown = await self?.shownTicket
                    try? await data.publish(current, as: Self.roomStatus)
                    try? await data.publish(shown, as: Self.roomTicket)
                }
            }
        } else {
            Self.log.note("status withdrawn")
        }
    }
}
