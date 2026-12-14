import struct BurrowCore.StatusKind
import Foundation
import PotooBurrow
import PotooInterface

extension RoomsModule {
    static let statusRefresh: Duration = .seconds(25)
    static let roomStatus = StatusKind<RoomStatus>(RoomStatus.self)

    /// The all-friends room this device hosts, as friends should see it; the one opened last
    /// when there are several.
    func hostedStatus() -> RoomStatus? {
        rooms.values
            .filter { $0.state.isHost && $0.state.kind == .friends(.allFriends) && !$0.state.isClosed }
            .max { $0.opened < $1.opened }
            .map { entry in
                RoomStatus(
                    room: entry.state.id, title: entry.state.spec.title, gameName: entry.state.spec.gameName, compatibility: entry.state.spec.compatibility,
                    phase: entry.sessions.isEmpty ? .waiting : .playing, players: entry.state.seats.seats.count, capacity: entry.state.spec.capacity, since: entry.opened
                )
            }
    }

    /// Publishes the hosted room's status when it changed, or withdraws it, and keeps it fresh
    /// while the room is open.
    func showRoom() async {
        guard let data = parts?.data else { return }
        let status = hostedStatus()
        guard status != shownRoom else { return }
        shownRoom = status
        roomKeeper?.cancel()
        roomKeeper = nil
        let kind = Self.roomStatus
        try? await data.publish(status, as: kind)
        if let status {
            Self.log.note("status room=\(status.room.rawValue) phase=\(status.phase.rawValue) players=\(status.players) capacity=\(status.capacity)")
            roomKeeper = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.statusRefresh)
                    guard !Task.isCancelled, let current = await self?.shownRoom else { return }
                    try? await data.publish(current, as: kind)
                }
            }
        } else {
            Self.log.note("status withdrawn")
        }
    }
}
