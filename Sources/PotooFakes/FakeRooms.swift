import Foundation
import PotooInterface

public actor FakeRooms: Rooms, RoomAdmitter {
    private struct Waiting {
        var request: JoinRequest
        var device: DeviceRef
        var seat: SeatRequest
        var answer: CheckedContinuation<Result<OnlineParameters, Reason>, Never>
    }

    private struct Hosted {
        var spec: RoomSpec
        var kind: RoomState.Kind
        var seats: SeatTable
        var ticket: Data
        var invites: [String: RoomInvite] = [:]
        var blocked: Set<PersonRef> = []
        var waiting: [UUID: Waiting] = [:]
        var closed = false
        var playing = false
        var opened = Date()
        var ownTitle: TitleID
    }

    private struct Joined {
        var state: RoomState
        var parameters: OnlineParameters
        var admitter: any RoomAdmitter
        var listing: String?
    }

    private let world: FakeWorld
    private let person: PersonRef
    private let device: DeviceInfo
    private let server: any RoomServer
    private var hosted: [RoomRef: Hosted] = [:]
    private var entered: [RoomRef: Joined] = [:]
    private var chats: [RoomRef: RoomChatLog] = [:]
    private var hidden: Set<String> = []
    private var blockedSeats: [RoomRef: Set<Int>] = [:]
    private var bridges: [RoomRef: [Task<Void, Never>]] = [:]
    private var attached: Set<RoomRef> = []
    private var entering = false
    private let hub = EventHub<RoomChange>()

    public init(world: FakeWorld, person: PersonRef, device: DeviceInfo, server: any RoomServer) {
        self.world = world
        self.person = person
        self.device = device
        self.server = server
        let changes = world.changes()
        let hub = self.hub
        Task {
            for await change in changes {
                switch change {
                case .status(kind: RoomStatus.descriptor.name), .status(kind: RoomTicketStatus.descriptor.name), .status(kind: PlayingStatus.descriptor.name): hub.send(.friendRooms)
                case .chat(let room): hub.send(.chat(room))
                case .room(let room): hub.send(.state(room))
                default: break
                }
            }
        }
    }

    public func friendRooms() async -> [FriendRoom] {
        var rooms: [FriendRoom] = []
        for (host, hostDevice, status) in await world.statuses(RoomStatus.self) where host != person {
            guard let ticket = await world.activityTicket(of: hostDevice) else { continue }
            rooms.append(Self.room(status, of: host, ticket: ticket))
        }
        for (host, hostDevice, shared) in await world.statuses(RoomTicketStatus.self) where host == person && hostDevice != device.id {
            if let status = shared.status { rooms.append(Self.room(status, of: host, ticket: shared.ticket)) }
        }
        return rooms.sorted { $0.since > $1.since }
    }

    private static func room(_ status: RoomStatus, of host: PersonRef, ticket: Data) -> FriendRoom {
        FriendRoom(host: host, pass: RoomPass(status: status, ticket: ticket), phase: status.phase, players: status.players, capacity: status.capacity, since: status.since)
    }

    private func showRoom() async {
        let shown = hosted.filter { !$0.value.closed && $0.value.kind == .friends }.max { $0.value.opened < $1.value.opened }
        let status = shown.map { id, entry in
            RoomStatus(room: id, title: entry.spec.title, gameName: entry.spec.gameName, compatibility: entry.spec.compatibility, phase: entry.playing ? .playing : .waiting, players: entry.seats.seats.count, capacity: entry.spec.capacity, since: entry.opened)
        }
        try? await world.setStatus(shown.flatMap { id, entry in RoomTicketStatus(room: id, ticket: entry.ticket, status: status) }, of: device.id, person: person)
        try? await world.setStatus(shown?.value.spec.access == .allFriends ? status : nil, of: device.id, person: person)
    }

    public func open(_ spec: RoomSpec, as host: SeatRequest) async throws(Reason) -> RoomState {
        try await run(spec, kind: .friends, host: host, identity: person)
    }

    public func openPublic(_ spec: RoomSpec, as host: SeatRequest, consented: Bool) async throws(Reason) -> RoomState {
        guard consented else { throw .publicConsentRequired }
        let state = try await run(spec, kind: .public, host: host, identity: PersonRef("temporary-\(UUID().uuidString.prefix(8).lowercased())"))
        let details = PublicRoomDetails(title: spec.title, gameName: spec.gameName, compatibility: spec.compatibility, openSeats: spec.capacity - 1)
        _ = try details.encoded()
        await world.list(state.id.rawValue, room: state.id, topics: PublicRoomDetails.topics(title: spec.title, compatibility: spec.compatibility), details: details)
        return state
    }

    public func setAccess(_ access: RoomAccess, of room: RoomRef) async throws(Reason) {
        guard var entry = hosted[room], entry.kind == .friends else { throw .notHost }
        entry.spec.access = access
        hosted[room] = entry
        await world.setActivityTicket(access == .allFriends ? entry.ticket : nil, of: device.id)
        hub.send(.state(room))
        await showRoom()
    }

    public func renewTicket(of room: RoomRef) async throws(Reason) -> RoomPass {
        guard var entry = hosted[room], entry.kind == .friends else { throw .notHost }
        entry.ticket = Data(UUID().uuidString.utf8)
        hosted[room] = entry
        await world.renewTicket(of: room, to: entry.ticket)
        if entry.spec.access == .allFriends { await world.setActivityTicket(entry.ticket, of: device.id) }
        hub.send(.state(room))
        await showRoom()
        return pass(of: room, entry)
    }

    public func setCapacity(_ capacity: Int, of room: RoomRef) async throws(Reason) {
        guard hosted[room] != nil else { throw .notHost }
        hosted[room]?.spec.capacity = max(capacity, hosted[room]?.seats.seats.count ?? 1)
        try await publish(room)
    }

    public func invite(_ chat: InviteChat, to room: RoomRef) async throws(Reason) -> RoomInvite {
        guard let entry = hosted[room], !entry.closed, entry.kind == .friends else { throw .roomClosed }
        let invite = RoomInvite(pass: pass(of: room, entry), expires: Date(timeIntervalSinceNow: 3600), state: inviteState(of: entry))
        let id = try await world.send(invite, from: person, to: Self.recipients(of: chat))
        hosted[room]?.invites[id] = invite
        return invite
    }

    private static func recipients(of chat: InviteChat) -> [PersonRef] {
        if case .person(let person) = chat { [person] } else { [] }
    }

    public func availability(of pass: RoomPass) async -> Availability {
        guard await world.isOpen(pass.room) else { return .unavailable(.roomClosed) }
        let latest = await world.messages(RoomInvite.self, for: person).last { $0.content.pass.room == pass.room }?.content
        if let latest, latest.pass.ticket == pass.ticket {
            guard latest.expires > Date() else { return .unavailable(.inviteExpired) }
            if latest.state == .full { return .unavailable(.roomFull) }
        }
        return (try? await world.admitter(of: pass.room, ticket: pass.ticket)) == nil ? .unavailable(.roomNotAllowed) : .available
    }

    public func publicRooms(title: TitleID, compatibility: RoomCompatibility) async -> [PublicRoomListing] {
        await world.listings(topics: PublicRoomDetails.topics(title: title, compatibility: compatibility)).filter { !hidden.contains($0.id) }
    }

    public func hide(_ listing: PublicRoomListing) async {
        hidden.insert(listing.id)
        hub.send(.publicRooms)
    }

    public func approve(_ request: JoinRequest, in room: RoomRef) async throws(Reason) {
        guard let waiting = hosted[room]?.waiting.removeValue(forKey: request.id) else { throw .notFound }
        do throws(Reason) {
            waiting.answer.resume(returning: .success(try await seat(request.guest, device: waiting.device, request: waiting.seat, room: room)))
        } catch {
            waiting.answer.resume(returning: .failure(error))
        }
        hub.send(.state(room))
    }

    public func deny(_ request: JoinRequest, in room: RoomRef) async throws(Reason) {
        guard let waiting = hosted[room]?.waiting.removeValue(forKey: request.id) else { throw .notFound }
        waiting.answer.resume(returning: .failure(.roomNotAllowed))
        hub.send(.state(room))
    }

    public func enter(_ entry: RoomEntry, as request: SeatRequest) async throws(Reason) -> RoomState {
        if let room = knownRoom(by: entry), let state = await state(of: room), state.isSeated { return state }
        let room: RoomRef
        switch entry {
        case .pass(let pass):
            try beginEntering()
            defer { entering = false }
            room = pass.room
            let admitter = try await world.admitter(of: room, ticket: pass.ticket)
            let parameters = try await admitter.admit(person, device: device.id, request: request, room: room)
            let state = RoomState(id: room, host: await world.host(of: room) ?? person, title: pass.title, ownTitle: request.title, gameName: pass.gameName, compatibility: pass.compatibility, services: parameters.services, kind: .friends, seats: parameters.seats, seat: parameters.seat)
            entered[room] = Joined(state: state, parameters: parameters, admitter: admitter)
        case .publicRoom(let listing, let consented):
            guard consented else { throw .publicConsentRequired }
            try beginEntering()
            defer { entering = false }
            let target = try await world.admitter(ofListing: listing.id)
            room = target.room
            let guest = PersonRef("temporary-\(UUID().uuidString.prefix(8).lowercased())")
            let parameters = try await target.admitter.ask(guest, device: device.id, request: request, room: room)
            let state = RoomState(id: room, host: await world.host(of: room) ?? guest, title: listing.details.title, ownTitle: request.title, gameName: listing.details.gameName, compatibility: listing.details.compatibility, services: parameters.services, kind: .public, seats: parameters.seats, seat: parameters.seat)
            entered[room] = Joined(state: state, parameters: parameters, admitter: target.admitter, listing: listing.id)
        }
        hub.send(.state(room))
        await leaveOthers(than: room)
        guard let state = await state(of: room) else { throw .roomClosed }
        return state
    }

    private func knownRoom(by entry: RoomEntry) -> RoomRef? {
        switch entry {
        case .pass(let pass): pass.room
        case .publicRoom(let listing, _): entered.first { $0.value.listing == listing.id }?.key
        }
    }

    public func online(in room: RoomRef, with compatibility: RoomCompatibility) async throws(Reason) -> OnlineParameters {
        guard let state = await state(of: room), !state.isClosed, let seat = state.seat else { throw .roomClosed }
        if let mismatch = compatibility.mismatch(with: state.compatibility) { throw mismatch }
        return OnlineParameters(seat: seat, seats: state.seats, services: state.services, lan: Self.lan.plan(seat: seat, server: !state.services.isEmpty))
    }

    func admit(_ guest: PersonRef, device guestDevice: DeviceRef, request: SeatRequest, room: RoomRef) async throws(Reason) -> OnlineParameters {
        guard let entry = hosted[room], !entry.closed else { throw .roomClosed }
        guard entry.kind == .friends else { throw .roomNotAllowed }
        return try await seat(guest, device: guestDevice, request: request, room: room)
    }

    func ask(_ guest: PersonRef, device guestDevice: DeviceRef, request: SeatRequest, room: RoomRef) async throws(Reason) -> OnlineParameters {
        guard let entry = hosted[room], !entry.closed, entry.kind == .public else { throw .roomClosed }
        if let mismatch = request.compatibility.mismatch(with: entry.spec.compatibility) { throw mismatch }
        let joinRequest = JoinRequest(guest: guest, requested: Date())
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { (answer: CheckedContinuation<Result<OnlineParameters, Reason>, Never>) in
                guard hosted[room] != nil, !Task.isCancelled else { return answer.resume(returning: .failure(.cancelled)) }
                hosted[room]?.waiting[joinRequest.id] = Waiting(request: joinRequest, device: guestDevice, seat: request, answer: answer)
                hub.send(.state(room))
            }
        } onCancel: {
            Task { await self.withdraw(joinRequest.id, from: room) }
        }
        return try result.get()
    }

    private func withdraw(_ request: UUID, from room: RoomRef) {
        guard let waiting = hosted[room]?.waiting.removeValue(forKey: request) else { return }
        waiting.answer.resume(returning: .failure(.cancelled))
        hub.send(.state(room))
    }

    func release(_ guestDevice: DeviceRef, from room: RoomRef) async {
        guard var entry = hosted[room], let seat = entry.seats.seat(of: guestDevice), seat.number != 1 else { return }
        entry.seats.seats.removeAll { $0.number == seat.number }
        entry.seats.version += 1
        hosted[room] = entry
        try? await publish(room)
    }

    public func attach(_ session: any EngineSession, to room: RoomRef) async throws(Reason) {
        guard let mine = hosted[room] != nil ? 1 : entered[room]?.parameters.seat else { throw .notFound }
        guard let traffic = await world.traffic(of: room) else { throw .roomClosed }
        guard let port = await session.lan() else { throw .unsupported }
        let events = session.events()
        let changes = world.changes()
        let world = self.world
        let incoming = Task {
            for await carried in traffic where carried.from != mine && (carried.to == nil || carried.to == mine) {
                guard !self.isBlocked(seat: carried.from, in: room) else { continue }
                await port.deliver(carried.datagram)
            }
        }
        let tables = Task {
            var version = await world.seats(of: room)?.version ?? 0
            for await change in changes where change == .room(room) {
                guard let table = await world.seats(of: room), table.version > version else { continue }
                version = table.version
                try? await session.send(.seats(table))
            }
        }
        let outgoing = Task {
            for await datagram in port.datagrams() {
                let to = Self.lan.seat(of: datagram.to.address)
                await world.carry(RoomTraffic(from: mine, to: to, datagram: datagram), in: room)
            }
        }
        let ending = Task {
            for await event in events {
                if case .playable = event { await self.sessionPlayable(in: room) }
            }
            incoming.cancel()
            tables.cancel()
            outgoing.cancel()
            await self.sessionEnded(in: room)
        }
        attached.insert(room)
        await world.connect(device.id, true, in: room)
        bridges[room, default: []] += [incoming, tables, outgoing, ending]
    }

    private func sessionPlayable(in room: RoomRef) async {
        guard hosted[room] != nil else { return }
        hosted[room]?.playing = true
        await showRoom()
    }

    static let lan = FakeAddressPlan()

    public func leave(_ room: RoomRef) async {
        if hosted[room] != nil {
            await close(room)
            return
        }
        guard let entry = entered.removeValue(forKey: room) else { return }
        chats[room] = nil
        attached.remove(room)
        await world.connect(device.id, false, in: room)
        await entry.admitter.release(device.id, from: room)
        bridges.removeValue(forKey: room)?.forEach { $0.cancel() }
        hub.send(.state(room))
    }

    public func remove(seat: Int, from room: RoomRef) async throws(Reason) {
        guard let entry = hosted[room] else { throw .notHost }
        guard seat != 1, let device = entry.seats.seats.first(where: { $0.number == seat })?.device else { throw .notFound }
        await release(device, from: room)
    }

    public func silence(seat: Int, _ isSilenced: Bool, in room: RoomRef) async throws(Reason) {
        guard let entry = hosted[room] else { throw .notHost }
        guard seat != 1, entry.seats.seats.contains(where: { $0.number == seat }) else { throw .notFound }
    }

    public func block(seat: Int, in room: RoomRef) async throws(Reason) {
        if let entry = hosted[room] {
            guard let blocked = entry.seats.seats.first(where: { $0.number == seat }), seat != 1 else { throw .notFound }
            hosted[room]?.blocked.insert(blocked.person)
            await release(blocked.device, from: room)
        } else {
            guard entered[room] != nil else { throw .notFound }
            blockedSeats[room, default: []].insert(seat)
            hub.send(.state(room))
        }
    }

    public func close(_ room: RoomRef) async {
        guard hosted[room] != nil else { return }
        hosted[room]?.closed = true
        attached.remove(room)
        chats[room] = nil
        for waiting in (hosted[room]?.waiting ?? [:]).values {
            waiting.answer.resume(returning: .failure(.roomClosed))
        }
        hosted[room]?.waiting = [:]
        try? await editInvites(of: room)
        await world.closeRoom(room)
        await world.setActivityTicket(nil, of: device.id)
        await showRoom()
        if await server.isRunning() { await server.stop() }
        bridges.removeValue(forKey: room)?.forEach { $0.cancel() }
        hub.send(.closed(room))
    }

    public func joined() -> [RoomRef] {
        (hosted.filter { !$0.value.closed }.map(\.key) + Array(entered.keys)).sorted()
    }

    public func state(of room: RoomRef) async -> RoomState? {
        if let entry = hosted[room] {
            let isPublic = entry.kind == .public
            return RoomState(
                id: room, host: entry.seats.seats.first { $0.number == 1 }?.person ?? person, title: entry.spec.title, ownTitle: entry.ownTitle, gameName: entry.spec.gameName, compatibility: entry.spec.compatibility,
                services: entry.spec.services, capacity: entry.spec.capacity, kind: entry.kind, seats: entry.seats, seat: entry.seats.seats.first { $0.device == device.id }?.number, playing: await world.playing(in: room), isClosed: entry.closed,
                hosting: RoomState.Hosting(access: isPublic ? nil : entry.spec.access, pass: isPublic ? nil : pass(of: room, entry), requests: entry.waiting.values.map(\.request).sorted { $0.requested < $1.requested })
            )
        }
        guard var state = entered[room]?.state, let seats = await world.seats(of: room) else { return nil }
        state.seats = seats
        state.seat = seats.seat(of: device.id)?.number
        state.playing = await world.playing(in: room)
        state.isClosed = !(await world.isOpen(room))
        return state
    }

    public func diagnostics(of room: RoomRef) async -> RoomDiagnostics? {
        guard let seats = await world.seats(of: room) else { return nil }
        let services = hosted[room]?.spec.services ?? entered[room]?.parameters.services ?? []
        let matched: Bool? = services.isEmpty ? nil : (hosted[room] == nil ? true : await server.isRunning())
        let mine = hosted[room] != nil ? 1 : entered[room]?.parameters.seat
        return RoomDiagnostics(room: room, seatsVersion: seats.version, entered: mine.map { number in seats.seats.contains { $0.number == number } } ?? false, matched: matched, flows: await world.flows(of: room))
    }

    public func chat(of room: RoomRef) async -> RoomChat? {
        guard let state = await state(of: room), !state.isClosed else { return nil }
        for line in await world.said(in: room) { _ = chats[room, default: RoomChatLog()].take(line) }
        let blocked = Set(state.seats.seats.filter { blockedSeats[room]?.contains($0.number) == true }.map(\.person))
        return chats[room, default: RoomChatLog()].chat(as: state.seat.flatMap { state.seats.seat($0) }.map(RoomLine.Author.init), hiding: blocked)
    }

    public func say(_ body: RoomLine.Body, in room: RoomRef) async throws(Reason) {
        let body = try body.sayable()
        guard let state = await state(of: room), !state.isClosed, let seat = state.seat.flatMap({ state.seats.seat($0) }) else { throw .roomClosed }
        guard await world.say(body, by: seat, in: room) else { throw .busy }
    }

    public func sayAgain(_ line: UUID, in room: RoomRef) async throws(Reason) {
        throw .notFound
    }

    public func markChatRead(in room: RoomRef) {
        guard chats[room]?.markRead() == true else { return }
        hub.send(.chat(room))
    }

    public nonisolated func changes() -> AsyncStream<RoomChange> {
        hub.subscribe()
    }

    private func run(_ spec: RoomSpec, kind: RoomState.Kind, host: SeatRequest, identity: PersonRef) async throws(Reason) -> RoomState {
        try beginEntering()
        defer { entering = false }
        let id = RoomRef.random()
        let seats = SeatTable(room: id, version: 1, seats: [Seat(number: 1, person: identity, device: device.id, userSlot: host.userSlot, account: host.account, name: host.name)])
        let entry = Hosted(spec: spec, kind: kind, seats: seats, ticket: Data(UUID().uuidString.utf8), ownTitle: host.title)
        hosted[id] = entry
        if !spec.services.isEmpty {
            do throws(Reason) {
                try await server.start(RoomServerConfiguration(room: id, title: spec.title, services: spec.services))
            } catch {
                hosted[id] = nil
                throw error
            }
        }
        await world.openRoom(id, host: identity, admitter: self, ticket: entry.ticket)
        await world.publish(seats)
        if kind == .friends, spec.access == .allFriends { await world.setActivityTicket(entry.ticket, of: device.id) }
        hub.send(.state(id))
        await showRoom()
        await leaveOthers(than: id)
        return await state(of: id)!
    }

    private func beginEntering() throws(Reason) {
        if let open = hosted.first(where: { !$0.value.closed }) { throw Reason.hostingRoom.with(["room": open.key.rawValue]) }
        guard attached.isEmpty else { throw .gameRunning }
        guard !entering else { throw .busy }
        entering = true
    }

    private func leaveOthers(than room: RoomRef) async {
        for other in entered.keys where other != room { await leave(other) }
    }

    private func seat(_ guest: PersonRef, device guestDevice: DeviceRef, request: SeatRequest, room: RoomRef) async throws(Reason) -> OnlineParameters {
        guard var entry = hosted[room], !entry.closed else { throw .roomClosed }
        guard !entry.blocked.contains(guest) else { throw .roomNotAllowed }
        if let mismatch = request.compatibility.mismatch(with: entry.spec.compatibility) { throw mismatch }
        let number: Int
        if let seat = entry.seats.seat(of: guestDevice) {
            number = seat.number
        } else {
            guard entry.seats.seats.count < entry.spec.capacity else { throw .roomFull }
            number = (entry.seats.seats.map(\.number).max() ?? 0) + 1
        }
        entry.seats.seats.removeAll { $0.number == number }
        entry.seats.seats.append(Seat(number: number, person: guest, device: guestDevice, userSlot: request.userSlot, account: request.account, name: request.name))
        entry.seats.seats.sort { $0.number < $1.number }
        entry.seats.version += 1
        hosted[room] = entry
        try await publish(room)
        return OnlineParameters(seat: number, seats: entry.seats, services: entry.spec.services, lan: Self.lan.plan(seat: number, server: !entry.spec.services.isEmpty))
    }

    private func isBlocked(seat: Int, in room: RoomRef) -> Bool {
        blockedSeats[room]?.contains(seat) ?? false
    }

    private func sessionEnded(in room: RoomRef) async {
        attached.remove(room)
        await world.connect(device.id, false, in: room)
        if hosted[room]?.playing == true {
            hosted[room]?.playing = false
            await showRoom()
        }
    }

    private func publish(_ room: RoomRef) async throws(Reason) {
        guard let entry = hosted[room] else { return }
        await world.publish(entry.seats)
        try await editInvites(of: room)
        hub.send(.state(room))
        await showRoom()
    }

    private func editInvites(of room: RoomRef) async throws(Reason) {
        guard let entry = hosted[room] else { return }
        for (id, var invite) in entry.invites {
            invite.state = inviteState(of: entry)
            try await world.edit(id, to: invite)
            hosted[room]?.invites[id] = invite
        }
    }

    private func pass(of room: RoomRef, _ entry: Hosted) -> RoomPass {
        RoomPass(room: room, ticket: entry.ticket, title: entry.spec.title, gameName: entry.spec.gameName, compatibility: entry.spec.compatibility)
    }

    private func inviteState(of room: Hosted) -> RoomInvite.State {
        if room.closed { return .closed }
        if room.seats.seats.count >= room.spec.capacity { return .full }
        return .open(players: room.seats.seats.count, capacity: room.spec.capacity)
    }
}

struct FakeAddressPlan: Sendable {
    let network = LANAddress(10, 13, 0, 0)

    func address(of seat: Int) -> LANAddress { LANAddress(network.value | UInt32(seat)) }

    func seat(of address: LANAddress) -> Int? {
        address.value & 0xFFFF_0000 == network.value && address.value & 0xFFFF < 0xFF00 ? Int(address.value & 0xFFFF) : nil
    }

    func plan(seat: Int, server: Bool) -> LANPlan {
        LANPlan(address: address(of: seat), prefixLength: 16, server: server ? LANAddress(10, 13, 255, 252) : nil, natCheck: [LANAddress(10, 13, 255, 253), LANAddress(10, 13, 255, 254)])
    }
}
