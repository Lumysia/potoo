import Foundation
import PotooInterface

/// Rooms on one device. As a host it writes the seat table, admits friends holding the ticket
/// with a matching build, runs the room server for games that need one, and keeps its invites
/// current by editing them. As a member it only reads.
public actor FakeRooms: Rooms, RoomAdmitter {
    private struct Hosted {
        var spec: RoomSpec
        var seats: SeatTable
        var ticket: Data
        var invites: [String: RoomInvite] = [:]
        var closed = false
    }

    private struct Joined {
        var host: PersonID
        var invite: RoomInvite
        var parameters: OnlineParameters
    }

    private let world: FakeWorld
    private let person: PersonID
    private let device: DeviceInfo
    private let server: any RoomServer
    private var hosted: [RoomID: Hosted] = [:]
    private var joined: [RoomID: Joined] = [:]
    private var bridges: [RoomID: [Task<Void, Never>]] = [:]
    private let hub = EventHub<RoomChange>()

    public init(world: FakeWorld, person: PersonID, device: DeviceInfo, server: any RoomServer) {
        self.world = world
        self.person = person
        self.device = device
        self.server = server
    }

    public func open(_ spec: RoomSpec) async throws(Reason) -> RoomState {
        let id = RoomID.random()
        let seats = SeatTable(room: id, version: 1, seats: [Seat(number: 1, person: person, device: device.id, userSlot: .primary, accounts: [])])
        let room = Hosted(spec: spec, seats: seats, ticket: Data(UUID().uuidString.utf8))
        hosted[id] = room
        await world.openRoom(id, host: person, admitter: self, ticket: room.ticket)
        await world.publish(seats)
        if !spec.services.isEmpty {
            try await server.start(RoomServerConfiguration(room: id, title: spec.title, services: spec.services, seats: seats))
        }
        hub.send(.state(id))
        return RoomState(id: id, host: person, spec: spec, seats: seats, isHost: true)
    }

    public func invite(_ friend: PersonID, to room: RoomID) async throws(Reason) -> RoomInvite {
        guard let entry = hosted[room], !entry.closed else { throw Reason("room-closed") }
        let invite = RoomInvite(room: room, ticket: entry.ticket, title: entry.spec.title, gameName: entry.spec.gameName, compatibility: entry.spec.compatibility, expires: Date(timeIntervalSinceNow: 3600), state: state(of: entry))
        let id = try await world.send(invite, from: person, to: [friend])
        hosted[room]?.invites[id] = invite
        return invite
    }

    public func availability(of invite: RoomInvite) async -> Availability {
        let latest = await world.messages(RoomInvite.self, for: person).last { $0.content.room == invite.room }?.content ?? invite
        guard latest.expires > Date() else { return .unavailable(Reason("invite-expired")) }
        guard await world.isOpen(invite.room) else { return .unavailable(Reason("room-closed")) }
        switch latest.state {
        case .open: return .available
        case .full: return .unavailable(Reason("room-full"))
        case .closed: return .unavailable(Reason("room-closed"))
        }
    }

    public func enter(_ entry: RoomEntry, as request: SeatRequest) async throws(Reason) -> OnlineParameters {
        switch entry {
        case .hosting(let room):
            return try await admit(person, device: device.id, request: request, room: room)
        case .invited(let invite):
            let admitter = try await world.admitter(of: invite.room, ticket: invite.ticket)
            let parameters = try await admitter.admit(person, device: device.id, request: request, room: invite.room)
            joined[invite.room] = Joined(host: await world.host(of: invite.room) ?? person, invite: invite, parameters: parameters)
            hub.send(.state(invite.room))
            return parameters
        }
    }

    func admit(_ guest: PersonID, device guestDevice: DeviceID, request: SeatRequest, room: RoomID) async throws(Reason) -> OnlineParameters {
        guard var entry = hosted[room], !entry.closed else { throw Reason("room-closed") }
        if guest != person {
            guard await world.friends(of: person).contains(guest) else { throw Reason("not-a-friend") }
        }
        guard request.compatibility == entry.spec.compatibility else { throw Reason("build-mismatch", ["needed": entry.spec.compatibility.gameBuild.rawValue]) }
        let number: Int
        if let seat = entry.seats.seat(of: guestDevice) {
            number = seat.number
        } else {
            guard entry.seats.seats.count < entry.spec.capacity else { throw Reason("room-full") }
            number = (entry.seats.seats.map(\.number).max() ?? 0) + 1
        }
        entry.seats.seats.removeAll { $0.number == number }
        entry.seats.seats.append(Seat(number: number, person: guest, device: guestDevice, userSlot: request.userSlot, accounts: request.accounts))
        entry.seats.seats.sort { $0.number < $1.number }
        entry.seats.version += 1
        hosted[room] = entry
        try await publish(room)
        return OnlineParameters(seat: number, seats: entry.seats, services: entry.spec.services)
    }

    func release(_ guestDevice: DeviceID, from room: RoomID) async {
        guard var entry = hosted[room], let seat = entry.seats.seat(of: guestDevice), seat.number != 1 else { return }
        entry.seats.seats.removeAll { $0.number == seat.number }
        entry.seats.version += 1
        hosted[room] = entry
        try? await publish(room)
    }

    public func attach(_ session: any EngineSession, to room: RoomID) async {
        guard let mine = hosted[room] != nil ? 1 : joined[room]?.parameters.seat, let traffic = await world.traffic(of: room) else { return }
        let events = session.events()
        let changes = world.changes()
        let world = self.world
        let incoming = Task {
            for await packet in traffic where packet.from != mine && (packet.to == nil || packet.to == mine) {
                try? await session.send(.packet(packet))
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
            for await event in events {
                if case .packet(let packet) = event {
                    await world.carry(Packet(from: mine, to: packet.to, payload: packet.payload), in: room)
                }
            }
            incoming.cancel()
            tables.cancel()
            await self.sessionEnded(in: room)
        }
        bridges[room, default: []] += [incoming, tables, outgoing]
    }

    public func leave(_ room: RoomID) async {
        if hosted[room] != nil {
            await close(room)
            return
        }
        guard let entry = joined.removeValue(forKey: room) else { return }
        if let admitter = try? await world.admitter(of: room, ticket: entry.invite.ticket) {
            await admitter.release(device.id, from: room)
        }
        bridges.removeValue(forKey: room)?.forEach { $0.cancel() }
        hub.send(.state(room))
    }

    public func remove(seat: Int, from room: RoomID) async throws(Reason) {
        guard let entry = hosted[room] else { throw Reason("not-host") }
        guard let device = entry.seats.seats.first(where: { $0.number == seat })?.device else { throw .notFound }
        await release(device, from: room)
    }

    public func close(_ room: RoomID) async {
        guard hosted[room] != nil else { return }
        hosted[room]?.closed = true
        try? await editInvites(of: room)
        await world.closeRoom(room)
        if await server.isRunning() { await server.stop() }
        bridges.removeValue(forKey: room)?.forEach { $0.cancel() }
        hub.send(.closed(room))
    }

    public func state(of room: RoomID) async -> RoomState? {
        if let entry = hosted[room] {
            return RoomState(id: room, host: person, spec: entry.spec, seats: entry.seats, isHost: true, isClosed: entry.closed)
        }
        guard let entry = joined[room], let seats = await world.seats(of: room) else { return nil }
        let spec = RoomSpec(title: entry.invite.title, gameName: entry.invite.gameName, compatibility: entry.invite.compatibility, services: entry.parameters.services, capacity: seats.seats.count)
        return RoomState(id: room, host: entry.host, spec: spec, seats: seats, isHost: false, isClosed: !(await world.isOpen(room)))
    }

    public func diagnostics(of room: RoomID) async -> RoomDiagnostics? {
        guard let seats = await world.seats(of: room) else { return nil }
        let services = hosted[room]?.spec.services ?? joined[room]?.parameters.services ?? []
        let matched: Bool? = services.isEmpty ? nil : (hosted[room] == nil ? true : await server.isRunning())
        return RoomDiagnostics(room: room, seatsVersion: seats.version, entered: seats.seat(of: device.id) != nil, matched: matched, flows: await world.flows(of: room))
    }

    public nonisolated func changes() -> AsyncStream<RoomChange> {
        hub.subscribe()
    }

    private func sessionEnded(in room: RoomID) async {
        if joined[room] != nil {
            await leave(room)
        }
    }

    private func publish(_ room: RoomID) async throws(Reason) {
        guard let entry = hosted[room] else { return }
        await world.publish(entry.seats)
        if await server.isRunning() {
            try await server.update(entry.seats)
        }
        try await editInvites(of: room)
        hub.send(.state(room))
    }

    private func editInvites(of room: RoomID) async throws(Reason) {
        guard let entry = hosted[room] else { return }
        for (id, var invite) in entry.invites {
            invite.state = state(of: entry)
            try await world.edit(id, to: invite)
            hosted[room]?.invites[id] = invite
        }
    }

    private func state(of room: Hosted) -> RoomInvite.State {
        if room.closed { return .closed }
        if room.seats.seats.count >= room.spec.capacity { return .full }
        return .open(players: room.seats.seats.count, capacity: room.spec.capacity)
    }
}
