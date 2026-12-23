import BurrowCore
import Foundation
import PotooInterface

/// Rooms on Burrow's live rooms. Burrow decides who may enter and carries the traffic; this
/// module keeps the seat table (the host writes it, members read it), each device's virtual LAN
/// (`RoomNetwork`), and the room server on the host.
public actor RoomsModule: Rooms {
    /// What the module uses of the person's Burrow, once there is one.
    public struct Parts: Sendable {
        public var live: any Live
        public var conversations: any Conversations
        public var data: AppData
        public var directory: FriendDirectory
        /// This device as Burrow knows it.
        public var me: PeerDevice
        /// Burrow's events, one stream per call.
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
        var room: any BurrowCore.Room
        var hosted: (any HostedRoom)?
        var link: BurrowLink
        var network: RoomNetwork
        var mySeat: Int?
        var requests: [UUID: BurrowCore.JoinRequest] = [:]
        var invites: [MessageID: RoomInvite] = [:]
        var blocked: Set<BurrowCore.PersonID> = []
        var blockedSeats: Set<Int> = []
        var present: Set<PeerDevice> = []
        var paths: [PeerDevice: BurrowCore.NetworkPath] = [:]
        var memberCount = 0
        var opened = Date()
        var flows: [Int: [Int: Int]] = [:]
        var loggedRoutes: [Int: RoomDiagnostics.Link.Route] = [:]
        var lastHeard: [Int: (packets: Int, at: ContinuousClock.Instant, quiet: Bool)] = [:]
        var matched: Set<Int> = []
        var seatAnswer: CheckedContinuation<Result<Int, Reason>, Never>?
        var sessions: [SessionID: any EngineSession] = [:]
        /// Records of players who weren't there to take them, by account and key.
        var undelivered: [String: [String: KeptRecord]] = [:]
        var tasks: [Task<Void, Never>] = []
    }

    let server: any RoomServer
    let records: RecordsModule
    private let serverLog: @Sendable (String) -> Void
    let sentInvites: SentInvites?
    var parts: Parts?
    var rooms: [PotooInterface.RoomID: Entry] = [:]
    var hidden: Set<String> = []
    var listings: [String: [PublicRoom]] = [:]
    var listingWatchers: [String: Task<Void, Never>] = [:]
    var statuses: [StatusEntry<RoomStatus>] = []
    var statusWatcher: Task<Void, Never>?
    var ticketWatcher: Task<Void, Never>?
    var shownRoom: RoomStatus?
    var shownTicket: RoomTicketStatus?
    var ownTickets: [PotooInterface.RoomID: Data] = [:]
    var ownTicketWatcher: Task<Void, Never>?
    var roomKeeper: Task<Void, Never>?
    private var opening = false
    let hub = EventHub<RoomChange>()

    /// `sentInvites` is the file that remembers this device's open invitations between starts;
    /// without one, an invitation whose room ended with the app stays as it was.
    /// `serverLog` takes the lines the room server writes while this device hosts.
    /// `records` keeps what the games' online play leaves behind.
    public init(server: any RoomServer, records: RecordsModule, sentInvites: URL? = nil, serverLog: @escaping @Sendable (String) -> Void = Log("room-server").note) {
        self.server = server
        self.records = records
        self.serverLog = serverLog
        self.sentInvites = sentInvites.map(SentInvites.init(file:))
    }

    /// Uses this Burrow from now on; until the first, rooms need an online identity.
    public func connect(_ parts: Parts) {
        self.parts = parts
        statusWatcher?.cancel()
        statusWatcher = nil
        ticketWatcher?.cancel()
        ticketWatcher = nil
        ownTicketWatcher?.cancel()
        ownTicketWatcher = nil
        ownTickets = [:]
        roomKeeper?.cancel()
        roomKeeper = nil
        shownRoom = nil
        shownTicket = nil
        Task { await showRoom() }
        Task { await closeLeftInvites() }
        listingWatchers.values.forEach { $0.cancel() }
        listingWatchers = [:]
        listings = [:]
    }

    func connected() throws(Reason) -> Parts {
        guard let parts else { throw .noOnlineIdentity }
        return parts
    }

    public nonisolated func changes() -> AsyncStream<RoomChange> {
        hub.subscribe()
    }

    public func joined() -> [PotooInterface.RoomID] {
        rooms.keys.sorted()
    }

    public func state(of room: PotooInterface.RoomID) -> RoomState? {
        guard let entry = rooms[room] else { return nil }
        var state = entry.state
        state.seat = entry.mySeat
        return state
    }

    private func beginOpening() throws(Reason) {
        if let hosted = rooms.values.first(where: { $0.state.isHost && !$0.state.isClosed }) {
            throw Reason.hostingRoom.with(["room": hosted.state.id.rawValue])
        }
        guard !opening else { throw .busy }
        opening = true
    }

    public func open(_ spec: RoomSpec, as host: SeatRequest) async throws(Reason) -> RoomState {
        let parts = try connected()
        try beginOpening()
        defer { opening = false }
        let room: any BurrowCore.FriendRoom
        do {
            room = try await parts.live.openRoom(access: BurrowCore.RoomAccess(spec.access), guestLimit: spec.capacity - 1)
        } catch {
            throw Reason(error)
        }
        return try await run(room, spec: spec, kind: .friends(spec.access), host: Self.seat(for: host, person: Self.person(parts.me.person), device: PotooInterface.DeviceID(parts.me.device.description)))
    }

    public func openPublic(_ spec: RoomSpec, as host: SeatRequest, consented: Bool) async throws(Reason) -> RoomState {
        guard consented else { throw .publicConsentRequired }
        let details = try PublicRoomDetails(title: spec.title, gameName: spec.gameName, compatibility: spec.compatibility, openSeats: spec.capacity - 1).encoded()
        let live = try connected().live
        try beginOpening()
        defer { opening = false }
        let room: any PublicRoomHost
        do {
            room = try await live.openPublicRoom(topics: [Self.topic(spec.title, spec.compatibility.gameBuild)], details: details, guestLimit: spec.capacity - 1)
        } catch {
            throw Reason(error)
        }
        return try await run(room, spec: spec, kind: .public, host: Self.seat(for: host, person: .random(), device: .random()))
    }

    private func run(_ room: any HostedRoom, spec: RoomSpec, kind: RoomState.Kind, host: Seat) async throws(Reason) -> RoomState {
        let id = PotooInterface.RoomID(room.id.description)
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
        var state = RoomState(id: id, host: host.person, spec: spec, kind: kind, seats: SeatTable(room: id, version: 1, seats: [host]), isHost: true, seat: host.number)
        if case .friends = kind, let friendRoom = room as? any BurrowCore.FriendRoom { state.pass = pass(for: state, ticket: friendRoom.ticket) }
        var entry = Entry(state: state, room: room, hosted: room, link: link, network: RoomNetwork(link: link, server: serving ? server : nil), mySeat: host.number)
        entry.tasks = listen(to: room, in: id)
        if serving { entry.tasks.append(logServer()) }
        if serving, case .friends = kind { entry.tasks.append(await keepRecords(of: spec.title, in: id)) }
        if let publicRoom = room as? any PublicRoomHost {
            entry.tasks.append(Task { [weak self] in
                for await request in publicRoom.requests { await self?.asked(request, in: id) }
            })
        }
        if serving { entry.tasks.append(followScores(in: id, of: spec.title)) }
        rooms[id] = entry
        Self.log.note("open room=\(id.rawValue) kind=\(kind.logName) services=\(spec.services.count) capacity=\(spec.capacity)")
        hub.send(.state(id))
        await showRoom()
        return state
    }

    private func logServer() -> Task<Void, Never> {
        let lines = server.logs()
        return Task { [serverLog] in
            for await line in lines { serverLog(line.event) }
        }
    }

    func pass(for state: RoomState, ticket: RoomTicket) -> RoomPass {
        RoomPass(room: state.id, ticket: ticket.bytes, title: state.spec.title, gameName: state.spec.gameName, compatibility: state.spec.compatibility)
    }

    private func listen(to room: any BurrowCore.Room, in id: PotooInterface.RoomID) -> [Task<Void, Never>] {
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

    public func enter(_ entry: RoomEntry, as request: SeatRequest) async throws(Reason) -> OnlineParameters {
        switch entry {
        case .hosting(let id):
            guard let room = rooms[id], room.state.isHost else { throw .notHost }
            guard !room.state.isClosed else { throw .roomClosed }
            guard let seat = room.state.seats.seat(Self.hostSeat) else { throw .roomClosed }
            try await place(Self.seat(for: request, person: seat.person, device: seat.device), in: id)
            return try parameters(in: id)
        case .pass(let pass):
            let live = try connected().live
            let ticket = RoomTicket(bytes: pass.ticket)
            let joined = try await Self.join(pass.room.rawValue, within: Self.joinWait) { () async throws(BurrowError) in try await live.join(ticket) }
            let spec = RoomSpec(title: pass.title, gameName: pass.gameName, compatibility: pass.compatibility, capacity: 0)
            return try await take(joined, spec: spec, kind: .friends(.allFriends), as: request)
        case .publicRoom(let listing, let consented):
            guard consented else { throw .publicConsentRequired }
            guard let room = listings.values.joined().first(where: { $0.id.description == listing.id }) else { throw .roomClosed }
            let live = try connected().live
            let joined = try await Self.join(listing.id, within: Self.approvalWait) { () async throws(BurrowError) in try await live.join(room) }
            let spec = RoomSpec(title: listing.details.title, gameName: listing.details.gameName, compatibility: listing.details.compatibility, capacity: 0)
            return try await take(joined, spec: spec, kind: .public, as: request)
        }
    }

    private static func seat(for host: SeatRequest, person: PotooInterface.PersonID, device: PotooInterface.DeviceID) -> Seat {
        Seat(number: hostSeat, person: person, device: device, userSlot: host.userSlot, account: host.account, name: host.name ?? "Player \(hostSeat)")
    }

    private func take(_ joined: any JoinedRoom, spec: RoomSpec, kind: RoomState.Kind, as request: SeatRequest) async throws(Reason) -> OnlineParameters {
        let id = PotooInterface.RoomID(joined.id.description)
        let link = BurrowLink(room: joined, host: joined.host, hostSeat: Self.hostSeat)
        let state = RoomState(id: id, host: Self.person(joined.host.person), spec: spec, kind: kind, seats: SeatTable(room: id, version: 0, seats: []), isHost: false)
        var entry = Entry(state: state, room: joined, link: link, network: RoomNetwork(link: link, server: nil))
        entry.tasks = listen(to: joined, in: id) + [Task { [weak self] in
            let end = await joined.ended()
            await self?.ended(id, by: end)
        }]
        rooms[id] = entry
        let asked = ContinuousClock.now
        Self.log.note("seat room=\(id.rawValue) phase=asking")
        let answer = await withCheckedContinuation { (answer: CheckedContinuation<Result<Int, Reason>, Never>) in
            rooms[id]?.seatAnswer = answer
            Task {
                do throws(Reason) {
                    try await link.send(.notice(.request(account: request.account, name: request.name, userSlot: request.userSlot.rawValue, compatibility: request.compatibility)), to: Self.hostSeat)
                } catch {
                    await self.answer(.failure(error), in: id)
                }
                try? await Task.sleep(for: Self.seatWait)
                await self.answer(.failure(.roomUnreachable), in: id)
            }
        }
        switch answer {
        case .success(let seat):
            Self.log.note("seat room=\(id.rawValue) phase=seated seat=\(seat) ms=\((ContinuousClock.now - asked).milliseconds)")
            rooms[id]?.mySeat = seat
            await rooms[id]?.network.seated(seat, host: Self.hostSeat)
            hub.send(.state(id))
            await offerRecords(as: request.account, in: id)
            if let services = rooms[id]?.state.spec.services, !services.isEmpty { rooms[id]?.tasks.append(followScores(in: id, of: spec.title)) }
            return try parameters(in: id)
        case .failure(let reason):
            Self.log.problem("seat room=\(id.rawValue) phase=failed reason=\(reason.code) ms=\((ContinuousClock.now - asked).milliseconds)")
            await drop(id)
            throw reason
        }
    }

    func answer(_ result: Result<Int, Reason>, in id: PotooInterface.RoomID) {
        guard let waiter = rooms[id]?.seatAnswer else { return }
        if case .success(let seat) = result, rooms[id]?.state.seats.seat(seat) == nil { return }
        rooms[id]?.seatAnswer = nil
        waiter.resume(returning: result)
    }

    private func parameters(in id: PotooInterface.RoomID) throws(Reason) -> OnlineParameters {
        guard let entry = rooms[id], let seat = entry.mySeat else { throw .roomClosed }
        return OnlineParameters(seat: seat, seats: entry.state.seats, services: entry.state.spec.services, lan: RoomAddresses.plan(seat: seat, server: !entry.state.spec.services.isEmpty))
    }

    public func attach(_ session: any EngineSession, to id: PotooInterface.RoomID) async throws(Reason) {
        guard let entry = rooms[id], let seat = entry.mySeat else { throw .notFound }
        guard let port = await session.lan() else { throw .unsupported }
        let plan = RoomAddresses.plan(seat: seat, server: !entry.state.spec.services.isEmpty)
        await entry.network.attach(port, plan: plan, responder: server.responder(for: plan))
        rooms[id]?.sessions[session.id] = session
        Self.log.note("attach room=\(id.rawValue) session=\(session.id.rawValue) seat=\(seat)")
        await showRoom()
        let events = session.events()
        rooms[id]?.tasks.append(Task { [weak self] in
            for await _ in events {}
            await self?.sessionEnded(session.id, in: id)
        })
    }

    private func sessionEnded(_ session: SessionID, in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id], entry.sessions[session] != nil else { return }
        rooms[id]?.sessions[session] = nil
        await entry.network.detach()
        await showRoom()
        if !entry.state.isHost { await leave(id) }
    }

    public func leave(_ id: PotooInterface.RoomID) async {
        guard let entry = rooms[id] else { return }
        if entry.state.isHost {
            await close(id)
            return
        }
        await drop(id)
        if let joined = entry.room as? any JoinedRoom {
            afterward("leave", room: id) { await joined.leave() }
        }
    }

    public func close(_ id: PotooInterface.RoomID) async {
        guard rooms[id]?.state.isHost == true else { return }
        rooms[id]?.state.isClosed = true
        guard let entry = rooms[id] else { return }
        await drop(id)
        let invites = Self.editedInvites(of: entry)
        afterward("close", room: id) { [parts, sentInvites] in
            var closed: Set<MessageID> = []
            for (message, content) in invites where (try? await parts?.conversations.edit(message, to: content)) != nil { closed.insert(message) }
            Self.keepingInvites("closed") { () throws(Reason) in try sentInvites?.remove(closed) }
            await entry.hosted?.close()
        }
    }

    func drop(_ id: PotooInterface.RoomID) async {
        guard let entry = rooms.removeValue(forKey: id) else { return }
        Self.log.note("closed room=\(id.rawValue) host=\(entry.state.isHost)")
        entry.tasks.forEach { $0.cancel() }
        entry.seatAnswer?.resume(returning: .failure(.roomClosed))
        hub.send(.closed(id))
        afterward("disconnect", room: id) { await entry.network.close() }
        if entry.hosted != nil, !entry.state.spec.services.isEmpty { await server.stop() }
        await showRoom()
    }

    func afterward(_ step: String, room id: PotooInterface.RoomID, _ work: @escaping @Sendable () async -> Void) {
        Task {
            let started = ContinuousClock.now
            await work()
            Self.log.note("\(step) room=\(id.rawValue) phase=delivered ms=\((ContinuousClock.now - started).milliseconds)")
        }
    }

    private func ended(_ id: PotooInterface.RoomID, by end: RoomEnd) async {
        guard rooms[id] != nil else { return }
        Self.log.note("ended room=\(id.rawValue) by=\(end)")
        answer(.failure(end == .removed ? .roomNotAllowed : end == .unreachable ? .roomUnreachable : .roomClosed), in: id)
        await drop(id)
    }

    static func person(_ id: BurrowCore.PersonID) -> PotooInterface.PersonID {
        PotooInterface.PersonID(id.description)
    }

    static func topic(_ title: TitleID, _ build: GameBuildID) -> RoomTopic {
        RoomTopic(bytes: Data(PublicRoomDetails.topic(title: title, gameBuild: build).utf8))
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
