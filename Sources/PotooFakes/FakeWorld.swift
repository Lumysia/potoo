import Foundation
import PotooInterface

/// Everything that passes through is encoded with `Wire`, so flows on fakes exercise the real data
/// kinds.
public actor FakeWorld {
    public enum Change: Hashable, Sendable {
        case record(PersonRef, kind: String, key: String)
        case message(to: PersonRef, kind: String)
        case status(kind: String)
        case room(RoomRef)
        case chat(RoomRef)
        case publicRooms
    }

    public struct Message<Kind: DataKind>: Sendable {
        public var id: String
        public var from: PersonRef
        public var content: Kind
        public var attachments: [Digest]
    }

    private struct StoredMessage {
        var id: String
        var kind: String
        var version: UInt32
        var data: Data
        var from: PersonRef
        var attachments: [Digest]
    }

    private struct Room {
        var host: PersonRef
        weak var admitter: (any RoomAdmitter)?
        var ticket: Data
        var seats: SeatTable?
        var playing: Set<DeviceRef> = []
        var chat = RoomChatLog()
        var closed = false
        var flows: [[Int]: Int] = [:]
        let traffic = EventHub<RoomTraffic>(keepingNewest: 1024)
    }

    private var friends: [PersonRef: Set<PersonRef>] = [:]
    private var records: [PersonRef: [String: [String: Data]]] = [:]
    private var inbox: [PersonRef: [StoredMessage]] = [:]
    private var statuses: [String: [DeviceRef: (person: PersonRef, data: Data)]] = [:]
    private var files: [Digest: Data] = [:]
    private var rooms: [RoomRef: Room] = [:]
    private var listings: [String: (room: RoomRef, topics: [String], details: PublicRoomDetails)] = [:]
    private var activityTickets: [DeviceRef: Data] = [:]
    private let hub = EventHub<Change>(keepingNewest: 1024)

    public init() {}

    public nonisolated func changes() -> AsyncStream<Change> {
        hub.subscribe()
    }

    public func befriend(_ a: PersonRef, _ b: PersonRef) {
        friends[a, default: []].insert(b)
        friends[b, default: []].insert(a)
    }

    public func friends(of person: PersonRef) -> Set<PersonRef> {
        friends[person] ?? []
    }

    public func write<Kind: RecordKind>(_ record: Kind, for person: PersonRef) throws(Reason) {
        let data = try record.encoded()
        records[person, default: [:]][Kind.descriptor.name, default: [:]][record.recordKey] = data
        hub.send(.record(person, kind: Kind.descriptor.name, key: record.recordKey))
    }

    public func remove<Kind: RecordKind>(_ kind: Kind.Type, key: String, for person: PersonRef) {
        records[person]?[Kind.descriptor.name]?[key] = nil
        hub.send(.record(person, kind: Kind.descriptor.name, key: key))
    }

    public func records<Kind: RecordKind>(_ kind: Kind.Type, of person: PersonRef) -> [Kind] {
        (records[person]?[Kind.descriptor.name] ?? [:]).sorted { $0.key < $1.key }.compactMap { try? Kind.decoded(from: $0.value, version: Kind.descriptor.version) }
    }

    @discardableResult
    public func send<Kind: DataKind>(_ message: Kind, from sender: PersonRef, to recipients: [PersonRef], attachments: [Digest] = []) throws(Reason) -> String {
        let stored = StoredMessage(id: UUID().uuidString, kind: Kind.descriptor.name, version: Kind.descriptor.version, data: try message.encoded(), from: sender, attachments: attachments)
        for recipient in Set(recipients) {
            inbox[recipient, default: []].append(stored)
            hub.send(.message(to: recipient, kind: Kind.descriptor.name))
        }
        return stored.id
    }

    public func edit<Kind: DataKind>(_ id: String, to message: Kind) throws(Reason) {
        let data = try message.encoded()
        for (person, messages) in inbox {
            guard let index = messages.firstIndex(where: { $0.id == id }) else { continue }
            inbox[person]?[index].data = data
            hub.send(.message(to: person, kind: Kind.descriptor.name))
        }
    }

    public func messages<Kind: DataKind>(_ kind: Kind.Type, for person: PersonRef) -> [Message<Kind>] {
        (inbox[person] ?? []).filter { $0.kind == Kind.descriptor.name }.compactMap { stored in
            guard let content = try? Kind.decoded(from: stored.data, version: stored.version) else { return nil }
            return Message(id: stored.id, from: stored.from, content: content, attachments: stored.attachments)
        }
    }

    public func setStatus<Kind: DataKind>(_ status: Kind?, of device: DeviceRef, person: PersonRef) throws(Reason) {
        if let status {
            statuses[Kind.descriptor.name, default: [:]][device] = (person: person, data: try status.encoded())
        } else {
            statuses[Kind.descriptor.name]?[device] = nil
        }
        hub.send(.status(kind: Kind.descriptor.name))
    }

    public func statuses<Kind: DataKind>(_ kind: Kind.Type) -> [(person: PersonRef, device: DeviceRef, status: Kind)] {
        (statuses[Kind.descriptor.name] ?? [:]).sorted { $0.key < $1.key }.compactMap { device, entry in
            guard let status = try? Kind.decoded(from: entry.data, version: Kind.descriptor.version) else { return nil }
            return (entry.person, device, status)
        }
    }

    public func put(_ data: Data) -> Digest {
        let digest = FakeDigest.of(data)
        files[digest] = data
        return digest
    }

    public func file(_ digest: Digest) -> Data? {
        files[digest]
    }

    func openRoom(_ id: RoomRef, host: PersonRef, admitter: any RoomAdmitter, ticket: Data) {
        rooms[id] = Room(host: host, admitter: admitter, ticket: ticket)
        hub.send(.room(id))
    }

    func admitter(of room: RoomRef, ticket: Data) throws(Reason) -> any RoomAdmitter {
        guard let entry = rooms[room], !entry.closed else { throw .roomClosed }
        guard entry.ticket == ticket, let admitter = entry.admitter else { throw .roomNotAllowed }
        return admitter
    }

    func admitter(ofListing id: String) throws(Reason) -> (room: RoomRef, admitter: any RoomAdmitter) {
        guard let listing = listings[id], let entry = rooms[listing.room], !entry.closed, let admitter = entry.admitter else { throw .roomClosed }
        return (listing.room, admitter)
    }

    func renewTicket(of room: RoomRef, to ticket: Data) {
        rooms[room]?.ticket = ticket
        hub.send(.room(room))
    }

    func list(_ id: String, room: RoomRef, topics: [String], details: PublicRoomDetails) {
        listings[id] = (room, topics, details)
        hub.send(.publicRooms)
    }

    func listings(topics: [String]) -> [PublicRoomListing] {
        listings.filter { !Set($0.value.topics).isDisjoint(with: topics) && rooms[$0.value.room]?.closed == false }
            .map { PublicRoomListing(id: $0.key, details: $0.value.details) }.sorted { $0.id < $1.id }
    }

    public func activityTicket(of device: DeviceRef) -> Data? {
        activityTickets[device]
    }

    func setActivityTicket(_ ticket: Data?, of device: DeviceRef) {
        activityTickets[device] = ticket
        hub.send(.status(kind: PlayingStatus.descriptor.name))
    }

    func host(of room: RoomRef) -> PersonRef? {
        rooms[room]?.host
    }

    func isOpen(_ room: RoomRef) -> Bool {
        rooms[room].map { !$0.closed } ?? false
    }

    func publish(_ seats: SeatTable) {
        let before = rooms[seats.room]?.seats?.seats ?? seats.seats
        rooms[seats.room]?.seats = seats
        for seat in before where !seats.seats.contains(where: { $0.device == seat.device }) { say(.left, by: seat, in: seats.room) }
        for seat in seats.seats where !before.contains(where: { $0.device == seat.device }) { say(.joined, by: seat, in: seats.room) }
        hub.send(.room(seats.room))
    }

    func connect(_ device: DeviceRef, _ isConnected: Bool, in room: RoomRef) {
        if isConnected { rooms[room]?.playing.insert(device) } else { rooms[room]?.playing.remove(device) }
        hub.send(.room(room))
    }

    func playing(in room: RoomRef) -> Set<Int> {
        guard let entry = rooms[room] else { return [] }
        return Set((entry.seats?.seats ?? []).filter { entry.playing.contains($0.device) }.map(\.number))
    }

    func seats(of room: RoomRef) -> SeatTable? {
        rooms[room]?.seats
    }

    @discardableResult
    func say(_ body: RoomLine.Body, by seat: Seat, in room: RoomRef) -> Bool {
        guard rooms[room]?.closed == false, rooms[room]?.chat.add(body, by: RoomLine.Author(seat)) != nil else { return false }
        hub.send(.chat(room))
        return true
    }

    func said(in room: RoomRef) -> [SaidLine] {
        rooms[room]?.chat.said ?? []
    }

    func closeRoom(_ room: RoomRef) {
        rooms[room]?.closed = true
        for (id, listing) in listings where listing.room == room { listings[id] = nil }
        rooms[room]?.traffic.finish()
        hub.send(.room(room))
    }

    func traffic(of room: RoomRef) -> AsyncStream<RoomTraffic>? {
        rooms[room]?.traffic.subscribe()
    }

    func carry(_ traffic: RoomTraffic, in room: RoomRef) {
        guard let entry = rooms[room], !entry.closed else { return }
        for seat in (entry.seats?.seats ?? []).map(\.number) where seat != traffic.from && (traffic.to == nil || traffic.to == seat) {
            rooms[room]?.flows[[traffic.from, seat], default: 0] += 1
        }
        entry.traffic.send(traffic)
    }

    func flows(of room: RoomRef) -> [RoomDiagnostics.Flow] {
        (rooms[room]?.flows ?? [:]).map { RoomDiagnostics.Flow(from: $0.key[0], to: $0.key[1], packets: $0.value) }.sorted { ($0.from, $0.to) < ($1.from, $1.to) }
    }
}

struct RoomTraffic: Sendable {
    var from: Int
    var to: Int?
    var datagram: LANDatagram
}

protocol RoomAdmitter: AnyObject, Sendable {
    func admit(_ person: PersonRef, device: DeviceRef, request: SeatRequest, room: RoomRef) async throws(Reason) -> OnlineParameters
    func ask(_ guest: PersonRef, device: DeviceRef, request: SeatRequest, room: RoomRef) async throws(Reason) -> OnlineParameters
    func release(_ device: DeviceRef, from room: RoomRef) async
}

public enum FakeDigest {
    public static func of(_ data: Data) -> Digest {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return Digest("fake:" + String(hash, radix: 16))
    }

    public static func of(_ text: String) -> Digest {
        of(Data(text.utf8))
    }
}
