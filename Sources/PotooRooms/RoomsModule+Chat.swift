import Foundation
import PotooBurrow
import PotooInterface

extension RoomsModule {
    public func chat(of id: RoomRef) -> RoomChat? {
        guard let entry = rooms[id] else { return nil }
        let blocked = Set(entry.blocked.map { PersonRef($0) })
        return entry.chat.chat(as: entry.ownSeat.map(RoomLine.Author.init), hiding: blocked)
    }

    public func say(_ body: RoomLine.Body, in id: RoomRef) async throws(Reason) {
        let body = try body.sayable()
        guard let entry = rooms[id], let seat = entry.ownSeat else { throw .roomClosed }
        if entry.state.isHost {
            guard add(body, by: RoomLine.Author(seat), in: id) else { throw .busy }
        } else if let line = rooms[id]?.chat.queue(body) {
            carry(line, in: id)
        }
    }

    public func sayAgain(_ line: UUID, in id: RoomRef) async throws(Reason) {
        guard rooms[id] != nil else { throw .roomClosed }
        guard let line = rooms[id]?.chat.queueAgain(line) else { throw .notFound }
        carry(line, in: id)
    }

    public func markChatRead(in id: RoomRef) {
        guard rooms[id]?.chat.markRead() == true else { return }
        hub.send(.chat(id))
    }

    /// Lines leave in the order they were said, so one task sends them; the host's copy coming
    /// back is what makes a line sent.
    func sendLines(in id: RoomRef, through link: BurrowLink) {
        let (lines, outbox) = AsyncStream.makeStream(of: RoomChatLog.Unsent.self)
        rooms[id]?.outbox = outbox
        rooms[id]?.tasks.append(Task { [weak self] in
            for await line in lines {
                do throws(Reason) {
                    try await link.send(.notice(.say(line.id, line.body)), to: Self.hostSeat)
                } catch {
                    await self?.failed(line, in: id)
                }
            }
        })
    }

    private func carry(_ line: RoomChatLog.Unsent, in id: RoomRef) {
        rooms[id]?.outbox?.yield(line)
        hub.send(.chat(id))
        Task { [weak self, sayWait] in
            try? await Task.sleep(for: sayWait)
            await self?.failed(line, in: id)
        }
    }

    private func failed(_ line: RoomChatLog.Unsent, in id: RoomRef) {
        guard rooms[id]?.chat.fail(line) == true else { return }
        Self.log.problem("chat room=\(id.rawValue) phase=not-taken attempt=\(line.attempt)")
        hub.send(.chat(id))
    }

    func asked(toSay body: RoomLine.Body, as line: UUID, by number: Int, in id: RoomRef) {
        guard let seat = rooms[id]?.state.seats.seat(number), let body = try? body.sayable() else { return }
        add(body, as: line, by: RoomLine.Author(seat), in: id)
    }

    func told(_ line: SaidLine, in id: RoomRef) {
        if line.body.isSaid, (try? line.body.sayable()) == nil { return }
        guard rooms[id]?.chat.take(line) == true else { return }
        hub.send(.chat(id))
    }

    /// Whoever comes in reads what the room said before, then everyone reads that they came.
    func noteSeats(since before: SeatTable, in id: RoomRef) {
        guard let entry = rooms[id], entry.state.isHost else { return }
        let now = entry.state.seats.seats
        for seat in before.seats where !now.contains(where: { $0.device == seat.device }) {
            add(.left, by: RoomLine.Author(seat), in: id)
        }
        for seat in now where !before.seats.contains(where: { $0.device == seat.device }) {
            let kept = rooms[id]?.chat.said ?? []
            Task { for line in kept { try? await entry.link.send(.notice(.said(line)), to: seat.number) } }
            add(.joined, by: RoomLine.Author(seat), in: id)
        }
    }

    /// Only seats get the chat: someone Burrow let in but the host refused a seat reads nothing.
    @discardableResult
    private func add(_ body: RoomLine.Body, as line: UUID = UUID(), by author: RoomLine.Author, in id: RoomRef) -> Bool {
        guard let said = rooms[id]?.chat.add(body, id: line, by: author), let entry = rooms[id] else { return false }
        Self.log.note("chat room=\(id.rawValue) phase=taken line=\(said.number)")
        for seat in entry.state.seats.seats where seat.number != Self.hostSeat {
            Task { try? await entry.link.send(.notice(.said(said)), to: seat.number) }
        }
        hub.send(.chat(id))
        return true
    }
}

extension RoomsModule.Entry {
    var ownSeat: Seat? { state.seat.flatMap { state.seats.seat($0) } }
}
