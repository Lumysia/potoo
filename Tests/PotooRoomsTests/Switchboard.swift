import BurrowCore
import BurrowFake
import Foundation
import Synchronization

final class Switchboard: Sendable {
    let rooms = Mutex<[RoomID: TestHostedRoom]>([:])
    let listings = Mutex<[PublicRoom]>([])

    let accounts = Mutex<[String: String]>([:])

    func live(for me: PeerDevice) -> TestLive {
        TestLive(me: me, board: self)
    }
}

@MainActor
enum Fresh {
    static func peer() -> PeerDevice {
        let burrow = FakeBurrow(.fresh("Stranger"))
        return PeerDevice(person: burrow.me, device: burrow.thisDevice)
    }

    static func room() async -> RoomID {
        try! await FakeBurrow(.fresh("Room")).openRoom(access: .inviteOnly, guestLimit: nil).id
    }
}

final class Mailbox: Sendable {
    let messages: AsyncStream<RoomPacket>
    let datagrams: AsyncStream<RoomPacket>
    let messageIn: AsyncStream<RoomPacket>.Continuation
    let datagramIn: AsyncStream<RoomPacket>.Continuation
    let blocked = Mutex<Set<PeerDevice>>([])

    init() {
        (messages, messageIn) = AsyncStream.makeStream()
        (datagrams, datagramIn) = AsyncStream.makeStream()
    }

    func deliver(_ packet: RoomPacket, datagram: Bool) {
        guard !blocked.withLock({ $0.contains(packet.from) }) else { return }
        _ = (datagram ? datagramIn : messageIn).yield(packet)
    }

    func finish() {
        messageIn.finish()
        datagramIn.finish()
    }
}

final class TestHostedRoom: BurrowCore.FriendRoom, PublicRoomHost {
    struct State {
        var guests: [PeerDevice: TestJoinedRoom] = [:]
        var removed: Set<PersonID> = []
        var limit: Int?
        var access: BurrowCore.RoomAccess = .allFriends
        var ticket = RoomTicket(bytes: Data(UUID().uuidString.utf8))
        var waiting: [UUID: CheckedContinuation<Bool, Never>] = [:]
        var watchers: [UUID: AsyncStream<[RoomMember]>.Continuation] = [:]
    }

    let id: RoomID
    let me: PeerDevice
    let mailbox = Mailbox()
    let state = Mutex(State())
    let requests: AsyncStream<BurrowCore.JoinRequest>
    let asking: AsyncStream<BurrowCore.JoinRequest>.Continuation
    let isPublic: Bool
    let isDropping = Mutex(false)
    let isFailing = Mutex(false)
    let silenced = Mutex<Set<PeerDevice>>([])

    init(id: RoomID, me: PeerDevice, limit: Int?, isPublic: Bool) {
        self.id = id
        self.me = me
        self.isPublic = isPublic
        state.withLock { $0.limit = limit }
        (requests, asking) = AsyncStream.makeStream()
    }

    var ticket: RoomTicket { state.withLock { $0.ticket } }
    var access: BurrowCore.RoomAccess { state.withLock { $0.access } }
    var members: AsyncStream<[RoomMember]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [RoomMember].self)
        let roster = state.withLock { state in
            state.watchers[UUID()] = continuation
            return Self.roster(state, host: me)
        }
        continuation.yield(roster)
        return stream
    }
    var messages: AsyncStream<RoomPacket> { mailbox.messages }
    var datagrams: AsyncStream<RoomPacket> { mailbox.datagrams }

    static func roster(_ state: State, host: PeerDevice) -> [RoomMember] {
        [RoomMember(peer: host, isHost: true, path: NetworkPath(route: .direct, latency: .milliseconds(12), isSelected: true))]
            + state.guests.keys.map { RoomMember(peer: $0, isHost: false, path: NetworkPath(route: .relay("https://relay.example.net"), latency: .milliseconds(80), isSelected: true)) }
    }

    func admit(_ guest: PeerDevice, by ticket: RoomTicket?) async throws(BurrowError) -> TestJoinedRoom {
        let (limit, count, removed) = state.withLock { ($0.limit, $0.guests.count, $0.removed.contains(guest.person)) }
        guard !removed else { throw .notAllowed }
        if let ticket, ticket != self.ticket { throw .notAllowed }
        if let limit, count >= limit { throw .full }
        if isPublic {
            let request = BurrowCore.JoinRequest(guest: guest)
            let approved = await withCheckedContinuation { answer in
                state.withLock { $0.waiting[request.id] = answer }
                asking.yield(request)
            }
            guard approved else { throw .notAllowed }
        }
        let joined = TestJoinedRoom(id: id, host: me, me: guest, room: self)
        let (roster, watchers) = state.withLock { state in
            state.guests[guest] = joined
            return (Self.roster(state, host: me), Array(state.watchers.values))
        }
        watchers.forEach { $0.yield(roster) }
        return joined
    }

    func depart(_ guest: PeerDevice, as end: RoomEnd) {
        let (gone, roster, watchers) = state.withLock { state in
            (state.guests.removeValue(forKey: guest), Self.roster(state, host: me), Array(state.watchers.values))
        }
        gone?.end(end)
        watchers.forEach { $0.yield(roster) }
    }

    func route(_ bytes: Data, from sender: PeerDevice, to recipient: RoomRecipient, datagram: Bool) {
        guard !isDropping.withLock({ $0 }) else { return }
        let guests = state.withLock { $0.guests }
        let packet = RoomPacket(from: sender, bytes: bytes)
        switch recipient {
        case .member(let peer):
            if peer == me { mailbox.deliver(packet, datagram: datagram) } else { guests[peer]?.mailbox.deliver(packet, datagram: datagram) }
        case .everyone:
            if sender != me { mailbox.deliver(packet, datagram: datagram) }
            for (peer, guest) in guests where peer != sender { guest.mailbox.deliver(packet, datagram: datagram) }
        }
    }

    func send(_ message: Data, to recipient: RoomRecipient) async throws(ChannelError) {
        guard !isFailing.withLock({ $0 }) else { throw .unreachable }
        route(message, from: me, to: recipient, datagram: false)
    }
    func sendDatagram(_ datagram: Data, to recipient: RoomRecipient) throws(ChannelError) { route(datagram, from: me, to: recipient, datagram: true) }
    func block(_ member: PeerDevice) async { mailbox.blocked.withLock { _ = $0.insert(member) } }
    func setGuestLimit(_ limit: Int?) async throws(BurrowError) { state.withLock { $0.limit = limit } }
    func setAccess(_ access: BurrowCore.RoomAccess) async throws(BurrowError) { state.withLock { $0.access = access } }

    func renewTicket() async throws(BurrowError) -> RoomTicket {
        state.withLock { state in
            state.ticket = RoomTicket(bytes: Data(UUID().uuidString.utf8))
            return state.ticket
        }
    }

    func approve(_ request: BurrowCore.JoinRequest) async throws(BurrowError) {
        state.withLock { $0.waiting.removeValue(forKey: request.id) }?.resume(returning: true)
    }

    func deny(_ request: BurrowCore.JoinRequest) async {
        state.withLock { $0.waiting.removeValue(forKey: request.id) }?.resume(returning: false)
    }

    func update(details: Data) async throws(BurrowError) {}

    func remove(_ guest: PeerDevice) async {
        state.withLock { _ = $0.removed.insert(guest.person) }
        depart(guest, as: .removed)
    }

    func joinVoice() async throws(BurrowError) -> any VoiceLine { QuietLine() }
    func setVoiceAllowed(_ isAllowed: Bool) async {}
    func silence(_ member: PeerDevice, _ isSilenced: Bool) async { silenced.withLock { if isSilenced { $0.insert(member) } else { $0.remove(member) } } }

    func close() async {
        let guests = state.withLock { $0.guests.keys }
        for guest in guests { depart(guest, as: .closed) }
        mailbox.finish()
    }
}

final class TestJoinedRoom: JoinedRoom {
    let id: RoomID
    let host: PeerDevice
    let me: PeerDevice
    let room: TestHostedRoom
    let mailbox = Mailbox()
    private let end = Mutex<(RoomEnd?, [CheckedContinuation<RoomEnd, Never>])>((nil, []))

    init(id: RoomID, host: PeerDevice, me: PeerDevice, room: TestHostedRoom) {
        self.id = id
        self.host = host
        self.me = me
        self.room = room
    }

    var members: AsyncStream<[RoomMember]> { room.members }
    var messages: AsyncStream<RoomPacket> { mailbox.messages }
    var datagrams: AsyncStream<RoomPacket> { mailbox.datagrams }

    func send(_ message: Data, to recipient: RoomRecipient) async throws(ChannelError) {
        guard !room.isFailing.withLock({ $0 }) else { throw .unreachable }
        room.route(message, from: me, to: recipient, datagram: false)
    }
    func sendDatagram(_ datagram: Data, to recipient: RoomRecipient) throws(ChannelError) { room.route(datagram, from: me, to: recipient, datagram: true) }
    func block(_ member: PeerDevice) async { mailbox.blocked.withLock { _ = $0.insert(member) } }
    func joinVoice() async throws(BurrowError) -> any VoiceLine { QuietLine() }
    func leave() async { room.depart(me, as: .left) }

    func end(_ reason: RoomEnd) {
        let waiters = end.withLock { state in
            state.0 = state.0 ?? reason
            defer { state.1 = [] }
            return state.1
        }
        mailbox.finish()
        let reason = end.withLock { $0.0 } ?? reason
        waiters.forEach { $0.resume(returning: reason) }
    }

    func ended() async -> RoomEnd {
        await withCheckedContinuation { waiter in
            let done = end.withLock { state -> RoomEnd? in
                if let reason = state.0 { return reason }
                state.1.append(waiter)
                return nil
            }
            if let done { waiter.resume(returning: done) }
        }
    }
}

final class TestLive: Live {
    let me: PeerDevice
    let board: Switchboard

    init(me: PeerDevice, board: Switchboard) {
        self.me = me
        self.board = board
    }

    var incomingChannels: AsyncStream<any Channel> { AsyncStream { $0.finish() } }
    func setActivity(_ payload: Data?) async throws(BurrowError) {}
    func setHiddenFromFriends(_ hidden: Bool) async throws(BurrowError) {}
    func openChannel(_ name: ChannelName, to peer: PeerDevice) async throws(BurrowError) -> any Channel { throw .unreachable }

    func openRoom(access: BurrowCore.RoomAccess, guestLimit: Int?) async throws(BurrowError) -> any BurrowCore.FriendRoom {
        let room = TestHostedRoom(id: await Fresh.room(), me: me, limit: guestLimit, isPublic: false)
        try await room.setAccess(access)
        board.rooms.withLock { $0[room.id] = room }
        return room
    }

    func join(_ ticket: RoomTicket) async throws(BurrowError) -> any JoinedRoom {
        guard let room = board.rooms.withLock({ $0.values.first { !$0.isPublic && $0.ticket == ticket } }) else { throw .notAllowed }
        return try await room.admit(me, by: ticket)
    }

    func publicRooms(in topics: [RoomTopic]) -> AsyncStream<[PublicRoom]> {
        let listings = board.listings.withLock { $0.filter { !Set($0.topics).isDisjoint(with: topics) } }
        let rooms = board.rooms.withLock { $0 }
        return AsyncStream { stream in
            stream.yield(listings.map { listing in
                PublicRoom(id: listing.id, topics: listing.topics, details: listing.details, guests: rooms[listing.id]?.state.withLock { $0.guests.count } ?? 0, guestLimit: listing.guestLimit, expires: listing.expires, ticket: listing.ticket)
            })
        }
    }

    func openPublicRoom(topics: [RoomTopic], details: Data, guestLimit: Int?) async throws(BurrowError) -> any PublicRoomHost {
        let room = TestHostedRoom(id: await Fresh.room(), me: await Fresh.peer(), limit: guestLimit, isPublic: true)
        board.rooms.withLock { $0[room.id] = room }
        board.listings.withLock { $0.append(PublicRoom(id: room.id, topics: topics, details: details, guests: 0, guestLimit: guestLimit, expires: Date().addingTimeInterval(600), ticket: room.ticket)) }
        return room
    }

    func join(_ listing: PublicRoom) async throws(BurrowError) -> any JoinedRoom {
        guard let room = board.rooms.withLock({ $0[listing.id] }) else { throw .notFound }
        return try await room.admit(await Fresh.peer(), by: nil)
    }
}

struct QuietLine: VoiceLine {
    var people: AsyncStream<[VoicePerson]> { AsyncStream { $0.finish() } }
    var packets: AsyncStream<VoicePacket> { AsyncStream { $0.finish() } }
    var shares: AsyncStream<[GameShare]> { AsyncStream { $0.finish() } }

    func send(_ frame: VoiceFrame) {}
    func setMuted(_ muted: Bool) {}
    func share(_ details: Data) throws(BurrowError) -> any ShareLine { throw .notAllowed }
    func watch(_ sharer: PeerDevice) -> any WatchedShare { fatalError() }
    func leave() async {}
}
