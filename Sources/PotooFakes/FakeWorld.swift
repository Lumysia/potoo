import Foundation
import PotooInterface

/// The shared in-memory world that fakes run in: people and their devices, the personal
/// records, messages, statuses and files that Burrow would carry, and the rooms between them.
///
/// It stands in for the network only so that fakes on several devices can meet; modules use
/// Burrow's own interface for real. Everything that passes through it is encoded with `Wire`,
/// so flows on fakes exercise the real data kinds.
public actor FakeWorld {
    public enum Change: Hashable, Sendable {
        case record(PersonID, kind: String, key: String)
        case message(to: PersonID, kind: String)
        case status(kind: String)
        case room(RoomID)
        case publicRooms
    }

    public struct Message<Kind: DataKind>: Sendable {
        public var id: String
        public var from: PersonID
        public var content: Kind
        public var attachments: [Digest]
    }

    private struct StoredMessage {
        var id: String
        var kind: String
        var version: UInt32
        var data: Data
        var from: PersonID
        var attachments: [Digest]
    }

    private struct Room {
        var host: PersonID
        weak var admitter: (any RoomAdmitter)?
        var ticket: Data
        var seats: SeatTable?
        var closed = false
        var flows: [[Int]: Int] = [:]
        let traffic = EventHub<RoomTraffic>(keepingNewest: 1024)
    }

    private var friends: [PersonID: Set<PersonID>] = [:]
    private var records: [PersonID: [String: [String: Data]]] = [:]
    private var inbox: [PersonID: [StoredMessage]] = [:]
    private var statuses: [String: [DeviceID: (person: PersonID, data: Data)]] = [:]
    private var files: [Digest: Data] = [:]
    private var rooms: [RoomID: Room] = [:]
    private var listings: [String: (room: RoomID, topic: String, details: PublicRoomDetails)] = [:]
    private var activityTickets: [DeviceID: Data] = [:]
    private let hub = EventHub<Change>(keepingNewest: 1024)

    public init() {}

    public nonisolated func changes() -> AsyncStream<Change> {
        hub.subscribe()
    }

    public func befriend(_ a: PersonID, _ b: PersonID) {
        friends[a, default: []].insert(b)
        friends[b, default: []].insert(a)
    }

    public func friends(of person: PersonID) -> Set<PersonID> {
        friends[person] ?? []
    }

    public func write<Kind: RecordKind>(_ record: Kind, for person: PersonID) throws(Reason) {
        let data = try record.encoded()
        records[person, default: [:]][Kind.descriptor.name, default: [:]][record.recordKey] = data
        hub.send(.record(person, kind: Kind.descriptor.name, key: record.recordKey))
    }

    public func remove<Kind: RecordKind>(_ kind: Kind.Type, key: String, for person: PersonID) {
        records[person]?[Kind.descriptor.name]?[key] = nil
        hub.send(.record(person, kind: Kind.descriptor.name, key: key))
    }

    public func records<Kind: RecordKind>(_ kind: Kind.Type, of person: PersonID) -> [Kind] {
        (records[person]?[Kind.descriptor.name] ?? [:]).sorted { $0.key < $1.key }.compactMap { try? Kind.decoded(from: $0.value, version: Kind.descriptor.version) }
    }

    @discardableResult
    public func send<Kind: DataKind>(_ message: Kind, from sender: PersonID, to recipients: [PersonID], attachments: [Digest] = []) throws(Reason) -> String {
        let stored = StoredMessage(id: UUID().uuidString, kind: Kind.descriptor.name, version: Kind.descriptor.version, data: try message.encoded(), from: sender, attachments: attachments)
        for recipient in Set(recipients) {
            inbox[recipient, default: []].append(stored)
            hub.send(.message(to: recipient, kind: Kind.descriptor.name))
        }
        return stored.id
    }

    /// Replaces a sent message's content everywhere, as an author's edit does.
    public func edit<Kind: DataKind>(_ id: String, to message: Kind) throws(Reason) {
        let data = try message.encoded()
        for (person, messages) in inbox {
            guard let index = messages.firstIndex(where: { $0.id == id }) else { continue }
            inbox[person]?[index].data = data
            hub.send(.message(to: person, kind: Kind.descriptor.name))
        }
    }

    public func messages<Kind: DataKind>(_ kind: Kind.Type, for person: PersonID) -> [Message<Kind>] {
        (inbox[person] ?? []).filter { $0.kind == Kind.descriptor.name }.compactMap { stored in
            guard let content = try? Kind.decoded(from: stored.data, version: stored.version) else { return nil }
            return Message(id: stored.id, from: stored.from, content: content, attachments: stored.attachments)
        }
    }

    public func setStatus<Kind: DataKind>(_ status: Kind?, of device: DeviceID, person: PersonID) throws(Reason) {
        if let status {
            statuses[Kind.descriptor.name, default: [:]][device] = (person: person, data: try status.encoded())
        } else {
            statuses[Kind.descriptor.name]?[device] = nil
        }
        hub.send(.status(kind: Kind.descriptor.name))
    }

    public func statuses<Kind: DataKind>(_ kind: Kind.Type) -> [(person: PersonID, device: DeviceID, status: Kind)] {
        (statuses[Kind.descriptor.name] ?? [:]).sorted { $0.key < $1.key }.compactMap { device, entry in
            guard let status = try? Kind.decoded(from: entry.data, version: Kind.descriptor.version) else { return nil }
            return (entry.person, device, status)
        }
    }

    /// Stores a file the way Burrow would, by content, and returns its id.
    public func put(_ data: Data) -> Digest {
        let digest = FakeDigest.of(data)
        files[digest] = data
        return digest
    }

    public func file(_ digest: Digest) -> Data? {
        files[digest]
    }

    func openRoom(_ id: RoomID, host: PersonID, admitter: any RoomAdmitter, ticket: Data) {
        rooms[id] = Room(host: host, admitter: admitter, ticket: ticket)
        hub.send(.room(id))
    }

    func admitter(of room: RoomID, ticket: Data) throws(Reason) -> any RoomAdmitter {
        guard let entry = rooms[room], !entry.closed else { throw .roomClosed }
        guard entry.ticket == ticket, let admitter = entry.admitter else { throw .roomNotAllowed }
        return admitter
    }

    func admitter(ofListing id: String) throws(Reason) -> (room: RoomID, admitter: any RoomAdmitter) {
        guard let listing = listings[id], let entry = rooms[listing.room], !entry.closed, let admitter = entry.admitter else { throw .roomClosed }
        return (listing.room, admitter)
    }

    func renewTicket(of room: RoomID, to ticket: Data) {
        rooms[room]?.ticket = ticket
        hub.send(.room(room))
    }

    func list(_ id: String, room: RoomID, topic: String, details: PublicRoomDetails) {
        listings[id] = (room, topic, details)
        hub.send(.publicRooms)
    }

    func listings(topic: String) -> [PublicRoomListing] {
        listings.filter { $0.value.topic == topic && rooms[$0.value.room]?.closed == false }
            .map { PublicRoomListing(id: $0.key, details: $0.value.details) }.sorted { $0.id < $1.id }
    }

    /// The room ticket Burrow puts into a device's status for an open all-friends room.
    public func activityTicket(of device: DeviceID) -> Data? {
        activityTickets[device]
    }

    func setActivityTicket(_ ticket: Data?, of device: DeviceID) {
        activityTickets[device] = ticket
        hub.send(.status(kind: PlayingStatus.descriptor.name))
    }

    func host(of room: RoomID) -> PersonID? {
        rooms[room]?.host
    }

    func isOpen(_ room: RoomID) -> Bool {
        rooms[room].map { !$0.closed } ?? false
    }

    func publish(_ seats: SeatTable) {
        rooms[seats.room]?.seats = seats
        hub.send(.room(seats.room))
    }

    func seats(of room: RoomID) -> SeatTable? {
        rooms[room]?.seats
    }

    func closeRoom(_ room: RoomID) {
        rooms[room]?.closed = true
        for (id, listing) in listings where listing.room == room { listings[id] = nil }
        rooms[room]?.traffic.finish()
        hub.send(.room(room))
    }

    func traffic(of room: RoomID) -> AsyncStream<RoomTraffic>? {
        rooms[room]?.traffic.subscribe()
    }

    func carry(_ traffic: RoomTraffic, in room: RoomID) {
        guard let entry = rooms[room], !entry.closed else { return }
        for seat in (entry.seats?.seats ?? []).map(\.number) where seat != traffic.from && (traffic.to == nil || traffic.to == seat) {
            rooms[room]?.flows[[traffic.from, seat], default: 0] += 1
        }
        entry.traffic.send(traffic)
    }

    func flows(of room: RoomID) -> [RoomDiagnostics.Flow] {
        (rooms[room]?.flows ?? [:]).map { RoomDiagnostics.Flow(from: $0.key[0], to: $0.key[1], packets: $0.value) }.sorted { ($0.from, $0.to) < ($1.from, $1.to) }
    }
}

/// A datagram between seats of a room; `to` nil reaches every other seat.
struct RoomTraffic: Sendable {
    var from: Int
    var to: Int?
    var datagram: LANDatagram
}

/// The host side of a room, which decides who gets a seat.
protocol RoomAdmitter: AnyObject, Sendable {
    func admit(_ person: PersonID, device: DeviceID, request: SeatRequest, room: RoomID) async throws(Reason) -> OnlineParameters
    func ask(_ guest: PersonID, device: DeviceID, request: SeatRequest, room: RoomID) async throws(Reason) -> OnlineParameters
    func release(_ device: DeviceID, from room: RoomID) async
}

/// Digests for fakes: a stable 64-bit FNV-1a hash, enough to tell made-up contents apart.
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
