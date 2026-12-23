import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface
import Synchronization

final class BurrowLink: RoomLink {
    private let room: any BurrowCore.Room
    private let host: PeerDevice?
    private let peers = Mutex<[Int: PeerDevice]>([:])

    init(room: any BurrowCore.Room, host: PeerDevice?, hostSeat: Int) {
        self.room = room
        self.host = host
        if let host { peers.withLock { $0[hostSeat] = host } }
    }

    func update(_ table: SeatTable, hostSeat: Int) {
        var map: [Int: PeerDevice] = [:]
        for seat in table.seats where seat.number != hostSeat {
            if let peer = Self.peer(of: seat) { map[seat.number] = peer }
        }
        if let host { map[hostSeat] = host }
        peers.withLock { $0 = map }
    }

    func seat(of peer: PeerDevice) -> Int? {
        peers.withLock { $0.first { $0.value == peer }?.key }
    }

    func send(_ frame: RoomFrame, to seat: Int?) async throws(Reason) {
        try await send(frame, to: try recipient(seat))
    }

    func send(_ frame: RoomFrame, to recipient: RoomRecipient) async throws(Reason) {
        do {
            try await room.send(try frame.bytes, to: recipient)
        } catch {
            throw Reason.roomUnreachable
        }
    }

    func send(_ datagram: RoomDatagram, to seat: Int?) {
        guard let recipient = try? recipient(seat) else { return }
        try? room.sendDatagram(datagram.bytes, to: recipient)
    }

    private func recipient(_ seat: Int?) throws(Reason) -> RoomRecipient {
        guard let seat else { return .everyone }
        guard let peer = peers.withLock({ $0[seat] }) else { throw .notFound }
        return .member(peer)
    }

    static func peer(of seat: Seat) -> PeerDevice? {
        guard let person = PersonID(seat.person), let device = DeviceID(seat.device) else { return nil }
        return PeerDevice(person: person, device: device)
    }
}

extension Reason {
    init(_ error: BurrowError) {
        switch error {
        case .full: self = .roomFull
        case .notAllowed: self = .roomNotAllowed
        case .unreachable, .closed: self = .roomUnreachable
        case .notFound: self = .roomClosed
        case .invalid: self = .malformed
        case .tooLarge: self = .tooLarge
        default: self = Reason.unexpected.with(["burrow": String(describing: error)])
        }
    }
}
