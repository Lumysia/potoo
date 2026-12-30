import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface

public actor RoomsModule: Rooms {
    public struct Parts: Sendable {
        public var live: any Live
        public var conversations: any Conversations
        public var data: AppData
        public var directory: FriendDirectory
        public var me: PeerDevice
        public var events: @Sendable () -> AsyncStream<BurrowEvent>

        public init(live: any Live, conversations: any Conversations, data: AppData, directory: FriendDirectory, me: PeerDevice, events: @escaping @Sendable () -> AsyncStream<BurrowEvent>) {
            self.live = live
            self.conversations = conversations
            self.data = data
            self.directory = directory
            self.me = me
            self.events = events
        }
    }

    static let hostSeat = 1
    static let seatWait: Duration = .seconds(30)
    static let joinWait: Duration = .seconds(30)
    static let approvalWait: Duration = .seconds(120)
    static let inviteLife: TimeInterval = 24 * 3600
    static let heardInterval: Duration = .seconds(2)
    static let quietAfter: Duration = .seconds(3)

    struct Entry {
        var state: RoomState
        var role: Role
        var link: BurrowLink
        var network: RoomNetwork
        var blocked: Set<PersonID> = []
        var paths: [PeerDevice: BurrowCore.NetworkPath] = [:]
        var memberCount = 0
        var flows: [Int: [Int: Int]] = [:]
        var loggedRoutes: [Int: RoomDiagnostics.Link.Route] = [:]
        var lastHeard: [Int: (packets: Int, at: ContinuousClock.Instant, quiet: Bool)] = [:]
        var matched: Set<Int> = []
        var sessions: [SessionID: any EngineSession] = [:]
        var playable: Set<SessionID> = []
        var isInVoice = false
        var untold: Set<Told> = []
        var tasks: [Task<Void, Never>] = []
        var chat = RoomChatLog()
        var outbox: AsyncStream<RoomChatLog.Unsent>.Continuation?

        var host: Host? {
            get { if case .host(let host) = role { host } else { nil } }
            set { if let newValue { role = .host(newValue) } }
        }

        var guest: Guest? {
            get { if case .guest(let guest) = role { guest } else { nil } }
            set { if let newValue { role = .guest(newValue) } }
        }

        func sender(of packet: RoomPacket) -> Int? {
            packet.from == guest?.room.host ? RoomsModule.hostSeat : link.seat(of: packet.from)
        }
    }

    /// What the others show of this room, told as it stands whenever it changes.
    enum Told: Hashable {
        case table, playing, talkers, connected, voice
    }

    enum Role {
        case host(Host)
        case guest(Guest)
    }

    struct Host {
        let room: any HostedRoom
        let opened = Date()
        var requests: [UUID: BurrowCore.JoinRequest] = [:]
        var invites: [MessageID: RoomInvite] = [:]
        var present: Set<PeerDevice> = []
        var undelivered: [String: [String: KeptRecord]] = [:]
    }

    struct Guest {
        let room: any JoinedRoom
        let listing: String?
        var seatAnswer: FirstAnswer<Int>?
    }

    let server: any RoomServer
    let records: RecordsModule
    private let serverLog: @Sendable (String) -> Void
    let sentInvites: SentInvites?
    let sayWait: Duration
    /// How long after a notice that couldn't be sent it is sent again.
    let repeatWait: Duration
    var parts: Parts?
    var rooms: [RoomRef: Entry] = [:]
    var hidden: Set<String> = []
    var listings: [[String]: [PublicRoom]] = [:]
    var listingWatchers: [[String]: Task<Void, Never>] = [:]
    var listingWaits: [[String]: [FirstAnswer<Void>]] = [:]
    var statuses: [StatusEntry<RoomStatus>] = []
    var statusWatcher: Task<Void, Never>?
    var ticketWatcher: Task<Void, Never>?
    var shownRoom: KeptStatus<RoomStatus>?
    var shownTicket: KeptStatus<RoomTicketStatus>?
    var ownRooms: [RoomTicketStatus] = []
    var ownTicketWatcher: Task<Void, Never>?
    private var entering = false
    let hub = EventHub<RoomChange>()

    public init(server: any RoomServer, records: RecordsModule, sentInvites: URL? = nil, sayWait: Duration = .seconds(10), repeatWait: Duration = .seconds(2), serverLog: @escaping @Sendable (String) -> Void = Log("room-server").note) {
        self.server = server
        self.records = records
        self.sayWait = sayWait
        self.repeatWait = repeatWait
        self.serverLog = serverLog
        self.sentInvites = sentInvites.map(SentInvites.init(file:))
    }

    public func connect(_ parts: Parts) {
        disconnect()
        self.parts = parts
        shownRoom = KeptStatus(Self.roomStatus, in: parts.data)
        shownTicket = KeptStatus(Self.roomTicket, in: parts.data)
        Task { await showRoom() }
        Task { await closeLeftInvites() }
    }

    public func disconnect() {
        parts = nil
        for watcher in [statusWatcher, ticketWatcher, ownTicketWatcher] { watcher?.cancel() }
        (statusWatcher, ticketWatcher, ownTicketWatcher) = (nil, nil, nil)
        ownRooms = []
        shownRoom = nil
        shownTicket = nil
        listingWatchers.values.forEach { $0.cancel() }
        listingWatchers = [:]
        listingWaits.values.joined().forEach { $0.settle(.failure(.noOnlineIdentity)) }
        listingWaits = [:]
        listings = [:]
    }

    func connected() throws(Reason) -> Parts {
        guard let parts else { throw .noOnlineIdentity }
        return parts
    }

    public nonisolated func changes() -> AsyncStream<RoomChange> {
        hub.subscribe()
    }

    public func joined() -> [RoomRef] {
        rooms.keys.sorted()
    }

    public func state(of room: RoomRef) -> RoomState? {
        rooms[room]?.state
    }

    private func beginEntering() throws(Reason) {
        if let hosted = rooms.values.first(where: { $0.state.isHost && !$0.state.isClosed }) {
            throw Reason.hostingRoom.with(["room": hosted.state.id.rawValue])
        }
        guard rooms.values.allSatisfy(\.sessions.isEmpty) else { throw .gameRunning }
        guard !entering else { throw .busy }
        entering = true
    }

    private func leaveOthers(than id: RoomRef) async {
        for other in rooms.keys where other != id { await leave(other) }
    }

    public func open(_ spec: RoomSpec, as host: SeatRequest) async throws(Reason) -> RoomState {
        let parts = try connected()
        try beginEntering()
        defer { entering = false }
        let room: any BurrowCore.FriendRoom
        do {
            room = try await parts.live.openRoom(access: BurrowCore.RoomAccess(spec.access), guestLimit: spec.capacity - 1)
        } catch {
            throw Reason(error)
        }
        return try await run(room, spec: spec, kind: .friends, as: host, person: PersonRef(parts.me.person), device: DeviceRef(parts.me.device))
    }

    public func openPublic(_ spec: RoomSpec, as host: SeatRequest, consented: Bool) async throws(Reason) -> RoomState {
        guard consented else { throw .publicConsentRequired }
        let details = try PublicRoomDetails(title: spec.title, gameName: spec.gameName, compatibility: spec.compatibility, openSeats: spec.capacity - 1).encoded()
        let live = try connected().live
        try beginEntering()
        defer { entering = false }
        let room: any PublicRoomHost
        do {
            room = try await live.openPublicRoom(topics: Self.topics(spec.title, spec.compatibility), details: details, guestLimit: spec.capacity - 1)
        } catch {
            throw Reason(error)
        }
        return try await run(room, spec: spec, kind: .public, as: host, person: .random(), device: .random())
    }

    private func run(_ room: any HostedRoom, spec: RoomSpec, kind: RoomState.Kind, as request: SeatRequest, person: PersonRef, device: DeviceRef) async throws(Reason) -> RoomState {
        let id = RoomRef(room.id)
        let host = Seat(number: Self.hostSeat, person: person, device: device, userSlot: request.userSlot, account: request.account, name: request.name)
        let serving = !spec.services.isEmpty
        if serving {
            do throws(Reason) {
                try await server.start(RoomServerConfiguration(room: id, title: spec.title, services: spec.services))
            } catch {
                await room.close()
                throw error
            }
        }
        let link = BurrowLink(room: room, host: nil, hostSeat: Self.hostSeat)
        var state = RoomState(
            id: id, host: host.person, title: spec.title, ownTitle: request.title, gameName: spec.gameName, compatibility: spec.compatibility, services: spec.services, capacity: spec.capacity, kind: kind,
            seats: SeatTable(room: id, version: 1, seats: [host]), seat: host.number, hosting: RoomState.Hosting(access: kind == .friends ? spec.access : nil)
        )
        if kind == .friends, let friendRoom = room as? any BurrowCore.FriendRoom {
            let pass = pass(for: state, ticket: friendRoom.ticket)
            state.hosting?.pass = pass
        }
        var entry = Entry(state: state, role: .host(Host(room: room)), link: link, network: RoomNetwork(link: link, server: serving ? server : nil))
        entry.tasks = listen(to: room, in: id)
        if serving { entry.tasks.append(logServer()) }
        if serving, kind == .friends { entry.tasks.append(await keepRecords(of: spec.title, in: id)) }
        if let publicRoom = room as? any PublicRoomHost {
            entry.tasks.append(Task { [weak self] in
                for await request in publicRoom.requests { await self?.asked(request, in: id) }
            })
        }
        if serving { entry.tasks.append(followScores(in: id, of: spec.title)) }
        if serving, kind == .friends, let friends = followFriends(in: id) { entry.tasks.append(friends) }
        rooms[id] = entry
        Self.log.note("open room=\(id.rawValue) kind=\(state.logName) services=\(spec.services.count) capacity=\(spec.capacity)")
        hub.send(.state(id))
        await showRoom()
        await leaveOthers(than: id)
        return state
    }

    private func logServer() -> Task<Void, Never> {
        let lines = server.logs()
        return Task { [serverLog] in
            for await line in lines { serverLog(line.event) }
        }
    }

    func pass(for state: RoomState, ticket: RoomTicket) -> RoomPass {
        RoomPass(room: state.id, ticket: ticket.bytes, title: state.title, gameName: state.gameName, compatibility: state.compatibility)
    }

    private func listen(to room: any BurrowCore.Room, in id: RoomRef) -> [Task<Void, Never>] {
        [
            Task { [weak self] in
                for await packet in room.messages { await self?.received(packet, in: id) }
            },
            Task { [weak self] in
                for await packet in room.datagrams { await self?.receivedDatagram(packet, in: id) }
            },
            Task { [weak self] in
                for await members in room.members { await self?.members(members, in: id) }
            },
            Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.heardInterval)
                    await self?.tellHeard(in: id)
                }
            },
        ]
    }

    public func enter(_ entry: RoomEntry, as request: SeatRequest) async throws(Reason) -> RoomState {
        let live = try connected().live
        if let seated = seated(by: entry) { return seated }
        let state: RoomState
        switch entry {
        case .pass(let pass):
            try beginEntering()
            defer { entering = false }
            let ticket = RoomTicket(bytes: pass.ticket)
            let joined = try await Self.join(pass.room.rawValue, within: Self.joinWait) { () async throws(BurrowError) in try await live.join(ticket) }
            state = try await take(joined, title: pass.title, gameName: pass.gameName, compatibility: pass.compatibility, kind: .friends, as: request)
        case .publicRoom(let listing, let consented):
            guard consented else { throw .publicConsentRequired }
            guard let room = listings.values.joined().first(where: { $0.id.description == listing.id }) else { throw .roomClosed }
            try beginEntering()
            defer { entering = false }
            let joined = try await Self.join(listing.id, within: Self.approvalWait) { () async throws(BurrowError) in try await live.join(room) }
            state = try await take(joined, listing: listing.id, title: listing.details.title, gameName: listing.details.gameName, compatibility: listing.details.compatibility, kind: .public, as: request)
        }
        await leaveOthers(than: state.id)
        return state
    }

    private func seated(by entry: RoomEntry) -> RoomState? {
        let found = switch entry {
        case .pass(let pass): rooms[pass.room]
        case .publicRoom(let listing, _): rooms.values.first { $0.guest?.listing == listing.id }
        }
        return found.flatMap { $0.state.isSeated ? $0.state : nil }
    }

    private func take(_ joined: any JoinedRoom, listing: String? = nil, title: TitleID, gameName: String, compatibility: RoomCompatibility, kind: RoomState.Kind, as request: SeatRequest) async throws(Reason) -> RoomState {
        let id = RoomRef(joined.id)
        let link = BurrowLink(room: joined, host: joined.host, hostSeat: Self.hostSeat)
        let state = RoomState(id: id, host: PersonRef(joined.host.person), title: title, ownTitle: request.title, gameName: gameName, compatibility: compatibility, kind: kind, seats: SeatTable(room: id, version: 0, seats: []))
        var entry = Entry(state: state, role: .guest(Guest(room: joined, listing: listing)), link: link, network: RoomNetwork(link: link, server: nil))
        entry.tasks = listen(to: joined, in: id) + [Task { [weak self] in
            let end = await joined.ended()
            await self?.ended(id, by: end)
        }]
        rooms[id] = entry
        sendLines(in: id, through: link)
        let asked = ContinuousClock.now
        Self.log.note("seat room=\(id.rawValue) phase=asking")
        let answer = FirstAnswer<Int>()
        rooms[id]?.guest?.seatAnswer = answer
        Task {
            do throws(Reason) {
                try await link.send(.notice(.request(account: request.account, name: request.name, userSlot: request.userSlot.rawValue, compatibility: request.compatibility)), to: Self.hostSeat)
            } catch {
                answer.settle(.failure(error))
            }
        }
        switch await answer.outcome(within: Self.seatWait, late: .roomUnreachable) {
        case .success(let seat):
            Self.log.note("seat room=\(id.rawValue) phase=seated seat=\(seat) ms=\((ContinuousClock.now - asked).milliseconds)")
            rooms[id]?.state.seat = seat
            hub.send(.state(id))
            await offerRecords(as: request.account, in: id)
            if let services = rooms[id]?.state.services, !services.isEmpty {
                rooms[id]?.tasks.append(followScores(in: id, of: title))
                if kind == .friends, let friends = followFriends(in: id) { rooms[id]?.tasks.append(friends) }
            }
            guard let state = rooms[id]?.state else { throw .roomClosed }
            return state
        case .failure(let reason):
            Self.log.problem("seat room=\(id.rawValue) phase=failed reason=\(reason.code) ms=\((ContinuousClock.now - asked).milliseconds)")
            await drop(id)
            throw reason
        }
    }

    func answer(_ result: Result<Int, Reason>, in id: RoomRef) {
        if case .success(let seat) = result, rooms[id]?.state.seats.seat(seat) == nil { return }
        rooms[id]?.guest?.seatAnswer?.settle(result)
    }

    public func online(in id: RoomRef, with compatibility: RoomCompatibility) throws(Reason) -> OnlineParameters {
        guard let entry = rooms[id], !entry.state.isClosed, let seat = entry.state.seat else { throw .roomClosed }
        if let mismatch = compatibility.mismatch(with: entry.state.compatibility) { throw mismatch }
        return OnlineParameters(seat: seat, seats: entry.state.seats, services: entry.state.services, lan: RoomAddresses.plan(seat: seat, server: !entry.state.services.isEmpty))
    }

    public func attach(_ session: any EngineSession, to id: RoomRef) async throws(Reason) {
        guard let entry = rooms[id], let seat = entry.state.seat else { throw .notFound }
        guard let port = await session.lan() else { throw .unsupported }
        let plan = RoomAddresses.plan(seat: seat, server: !entry.state.services.isEmpty)
        await entry.network.attach(port, plan: plan, responder: server.responder(for: plan, services: entry.state.services))
        rooms[id]?.sessions[session.id] = session
        Self.log.note("attach room=\(id.rawValue) session=\(session.id.rawValue) seat=\(seat)")
        await tellConnected(in: id)
        await showRoom()
        let events = session.events()
        rooms[id]?.tasks.append(Task { [weak self] in
            for await event in events {
                if case .playable = event { await self?.sessionPlayable(session.id, in: id) }
            }
            await self?.sessionEnded(session.id, in: id)
        })
    }

    private func sessionPlayable(_ session: SessionID, in id: RoomRef) async {
        guard rooms[id]?.sessions[session] != nil else { return }
        rooms[id]?.playable.insert(session)
        await showRoom()
    }

    private func sessionEnded(_ session: SessionID, in id: RoomRef) async {
        guard let entry = rooms[id], entry.sessions[session] != nil else { return }
        rooms[id]?.sessions[session] = nil
        rooms[id]?.playable.remove(session)
        await entry.network.detach()
        await tellConnected(in: id)
        await showRoom()
    }

    /// The voice of a room this device sits in. It ends with the seat.
    public func voiceLine(in id: RoomRef) async throws(Reason) -> any VoiceLine {
        let room: (any BurrowCore.Room)? = switch rooms[id]?.role {
        case .host(let host): host.room
        case .guest(let guest): guest.room
        case nil: nil
        }
        guard let room else { throw .roomClosed }
        let line: any VoiceLine
        do { line = try await room.joinVoice() } catch { throw Reason(error) }
        await tellVoice(isIn: true, in: id)
        return RoomVoiceLine(line: line) { [weak self] in await self?.tellVoice(isIn: false, in: id) }
    }

    public func leave(_ id: RoomRef) async {
        switch rooms[id]?.role {
        case .host:
            await close(id)
        case .guest(let guest):
            await drop(id)
            afterward("leave", room: id) { await guest.room.leave() }
        case nil:
            return
        }
    }

    public func close(_ id: RoomRef) async {
        guard let host = rooms[id]?.host else { return }
        rooms[id]?.state.isClosed = true
        await drop(id)
        let invites = Self.editedInvites(host.invites, for: .closed)
        afterward("close", room: id) { [parts, sentInvites] in
            var closed: Set<MessageID> = []
            for (message, content) in invites where (try? await parts?.conversations.edit(message, to: content)) != nil { closed.insert(message) }
            Self.keepingInvites("closed") { () throws(Reason) in try sentInvites?.remove(closed) }
            await host.room.close()
        }
    }

    func drop(_ id: RoomRef) async {
        guard let entry = rooms.removeValue(forKey: id) else { return }
        Self.log.note("closed room=\(id.rawValue) host=\(entry.state.isHost)")
        entry.tasks.forEach { $0.cancel() }
        entry.guest?.seatAnswer?.settle(.failure(.roomClosed))
        hub.send(.closed(id))
        afterward("disconnect", room: id) { await entry.network.close() }
        if entry.state.isHost, !entry.state.services.isEmpty { await server.stop() }
        await showRoom()
    }

    func afterward(_ step: String, room id: RoomRef, _ work: @escaping @Sendable () async -> Void) {
        Task {
            let started = ContinuousClock.now
            await work()
            Self.log.note("\(step) room=\(id.rawValue) phase=delivered ms=\((ContinuousClock.now - started).milliseconds)")
        }
    }

    private func ended(_ id: RoomRef, by end: RoomEnd) async {
        guard rooms[id] != nil else { return }
        Self.log.note("ended room=\(id.rawValue) by=\(end)")
        answer(.failure(end == .removed ? .roomNotAllowed : end == .unreachable ? .roomUnreachable : .roomClosed), in: id)
        await drop(id)
    }

    static func topics(_ title: TitleID, _ compatibility: RoomCompatibility) -> [RoomTopic] {
        PublicRoomDetails.topics(title: title, compatibility: compatibility).map { RoomTopic(bytes: Data($0.utf8)) }
    }
}

extension BurrowCore.RoomAccess {
    init(_ access: PotooInterface.RoomAccess) {
        switch access {
        case .allFriends: self = .allFriends
        case .inviteOnly: self = .inviteOnly
        }
    }
}
