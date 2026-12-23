import BurrowCore
import Foundation
import PotooInterface

extension RoomsModule {
    func received(_ packet: RoomPacket, in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id], let frame = RoomFrame(packet.bytes) else { return }
        let sender = entry.state.isHost ? entry.link.seat(of: packet.from) : (packet.from == (entry.room as? any JoinedRoom)?.host ? Self.hostSeat : entry.link.seat(of: packet.from))
        guard case .notice(let notice) = frame else {
            if let sender, !entry.blockedSeats.contains(sender) { await entry.network.received(frame, from: sender) }
            return
        }
        switch notice {
        case .request(let account, let name, let slot, let compatibility):
            guard entry.state.isHost else { return }
            await seat(packet.from, account: account, name: name, slot: slot, compatibility: compatibility, in: id)
        case .seated(let seat):
            guard !entry.state.isHost, sender == Self.hostSeat else { return }
            rooms[id]?.mySeat = seat
            answer(.success(seat), in: id)
        case .refused(let reason):
            guard !entry.state.isHost, sender == Self.hostSeat else { return }
            answer(.failure(reason), in: id)
        case .table(let table, let services, let capacity):
            guard !entry.state.isHost, sender == Self.hostSeat, table.version > entry.state.seats.version else { return }
            rooms[id]?.state.spec.services = services
            rooms[id]?.state.spec.capacity = capacity
            await publish(table, in: id)
            if let seat = rooms[id]?.mySeat { answer(.success(seat), in: id) }
        case .heard(let seat, let from, let matched):
            guard let sender, sender == seat else { return }
            rooms[id]?.flows[seat] = from
            if sender == Self.hostSeat, !entry.state.isHost { rooms[id]?.matched = matched }
            hub.send(.diagnostics(id))
        case .records(let records):
            guard let sender else { return }
            await offered(records, by: sender, in: id)
        case .ownScoresOnly(let ownOnly):
            guard entry.state.isHost, let account = sender.flatMap({ entry.state.seats.seat($0) })?.account else { return }
            await server.showOwnScoresOnly(ownOnly, account: account)
        case .kept(let record):
            guard sender == Self.hostSeat else { return }
            await told(record, in: id)
        }
    }

    func receivedDatagram(_ packet: RoomPacket, in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id], let datagram = RoomDatagram(packet.bytes) else { return }
        let sender = packet.from == (entry.room as? any JoinedRoom)?.host ? Self.hostSeat : entry.link.seat(of: packet.from)
        guard let sender, !entry.blockedSeats.contains(sender) else { return }
        await entry.network.received(datagram, from: sender)
    }

    private func seat(_ guest: PeerDevice, account: String, name: String?, slot: Int, compatibility: RoomCompatibility, in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id] else { return }
        let refuse = { (reason: Reason) async in _ = try? await entry.link.send(.notice(.refused(reason)), to: RoomRecipient.member(guest)) }
        guard !entry.state.isClosed else { return await refuse(.roomClosed) }
        guard !entry.blocked.contains(guest.person) else { return await refuse(.roomNotAllowed) }
        if let mismatch = compatibility.mismatch(with: entry.state.spec.compatibility) { return await refuse(mismatch) }
        guard await isOwnAccount(account, of: guest, in: entry) else { return await refuse(.roomNotAllowed) }
        let device = PotooInterface.DeviceID(guest.device.description)
        let taken = Set(entry.state.seats.seats.map(\.number))
        let number = entry.state.seats.seat(of: device)?.number ?? (2...RoomAddresses.highestSeat).first { !taken.contains($0) }!
        guard taken.contains(number) || entry.state.seats.seats.count < entry.state.spec.capacity else { return await refuse(.roomFull) }
        let seat = Seat(number: number, person: Self.person(guest.person), device: device, userSlot: UserSlot(rawValue: slot) ?? .primary, account: account, name: name ?? "Player \(number)")
        try? await place(seat, in: id)
        try? await rooms[id]?.link.send(.notice(.seated(number)), to: number)
        rooms[id]?.present.insert(guest)
        await deliver(to: number, in: id)
    }

    /// The host writes a seat into the table and tells everyone.
    func place(_ seat: Seat, in id: PotooInterface.RoomID) async throws(Reason) {
        guard var table = rooms[id]?.state.seats else { throw .roomClosed }
        table.seats.removeAll { $0.number == seat.number || $0.device == seat.device }
        table.seats.append(seat)
        table.seats.sort { $0.number < $1.number }
        table.version += 1
        await publish(table, in: id)
    }

    func unseat(_ number: Int, in id: PotooInterface.RoomID) async {
        guard var table = rooms[id]?.state.seats, table.seat(number) != nil else { return }
        table.seats.removeAll { $0.number == number }
        table.version += 1
        await publish(table, in: id)
    }

    /// Takes a new seat table: the link and the network learn it, the host sends it on, and every
    /// session in the room gets it for its game's friend list.
    func publish(_ table: SeatTable, in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id] else { return }
        rooms[id]?.state.seats = table
        entry.link.update(table, hostSeat: Self.hostSeat)
        if entry.state.isHost {
            try? await entry.link.send(.notice(.table(table, services: entry.state.spec.services, capacity: entry.state.spec.capacity)), to: nil)
            await editInvites(of: id)
        }
        for session in entry.sessions.values { try? await session.send(.seats(table)) }
        logRoutes(in: id)
        hub.send(.state(id))
        if entry.state.isHost { await showRoom() }
    }

    func members(_ members: [RoomMember], in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id] else { return }
        let paths = Dictionary(members.compactMap { member in member.path.map { (member.peer, $0) } }, uniquingKeysWith: { $1 })
        if paths != entry.paths {
            rooms[id]?.paths = paths
            logRoutes(in: id)
            hub.send(.diagnostics(id))
        }
        if members.count != entry.memberCount {
            rooms[id]?.memberCount = members.count
            Self.log.note("members room=\(id.rawValue) count=\(members.count) away=\(members.count(where: \.isAway))")
        }
        guard entry.state.isHost else { return }
        let now = Set(members.filter { !$0.isHost }.map(\.peer))
        let gone = entry.present.subtracting(now)
        rooms[id]?.present = now
        for peer in gone {
            if let number = entry.state.seats.seat(of: PotooInterface.DeviceID(peer.device.description))?.number { await unseat(number, in: id) }
        }
    }

    private func logRoutes(in id: PotooInterface.RoomID) {
        guard let entry = rooms[id] else { return }
        for link in Self.links(entry) where entry.loggedRoutes[link.seat] != link.route {
            let first = entry.loggedRoutes[link.seat] == nil
            rooms[id]?.loggedRoutes[link.seat] = link.route
            Self.log.note("path room=\(id.rawValue) seat=\(link.seat) route=\(link.route) latency-ms=\(link.latency.map { String($0.milliseconds) } ?? "-")\(first ? " first" : "")")
        }
    }

    private func logQuiet(_ heard: [Int: Int], in id: PotooInterface.RoomID) {
        guard let entry = rooms[id], !entry.sessions.isEmpty else { return }
        let now = ContinuousClock.now
        for (seat, packets) in heard {
            guard let last = entry.lastHeard[seat] else {
                rooms[id]?.lastHeard[seat] = (packets, now, false)
                continue
            }
            if packets != last.packets {
                if last.quiet { Self.log.note("heard again room=\(id.rawValue) seat=\(seat) after-ms=\((now - last.at).milliseconds) packets=\(packets)") }
                rooms[id]?.lastHeard[seat] = (packets, now, false)
            } else if !last.quiet, now - last.at >= Self.quietAfter {
                Self.log.note("quiet room=\(id.rawValue) seat=\(seat) ms=\((now - last.at).milliseconds) packets=\(packets)")
                rooms[id]?.lastHeard[seat]?.quiet = true
            }
        }
    }

    func tellHeard(in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id], let seat = entry.mySeat else { return }
        let heard = await entry.network.heard
        logQuiet(heard, in: id)
        let matched = entry.state.isHost && !entry.state.spec.services.isEmpty ? await matchedSeats(in: entry) : entry.matched
        guard heard != entry.flows[seat] || matched != entry.matched else { return }
        rooms[id]?.flows[seat] = heard
        rooms[id]?.matched = matched
        try? await entry.link.send(.notice(.heard(seat: seat, from: heard, matched: matched)), to: nil)
        hub.send(.diagnostics(id))
    }

    private func matchedSeats(in entry: Entry) async -> Set<Int> {
        let accounts = await server.matched()
        return Set(entry.state.seats.seats.filter { accounts.contains($0.account) }.map(\.number))
    }

    public func diagnostics(of id: PotooInterface.RoomID) async -> RoomDiagnostics? {
        guard let entry = rooms[id] else { return nil }
        var heard = entry.flows
        if let seat = entry.mySeat { heard[seat] = await entry.network.heard }
        let flows = heard.flatMap { to, from in from.map { RoomDiagnostics.Flow(from: $0.key, to: to, packets: $0.value) } }.sorted { ($0.from, $0.to) < ($1.from, $1.to) }
        let entered = entry.mySeat.map { entry.state.seats.seat($0) != nil } ?? false
        let links = Self.links(entry)
        return RoomDiagnostics(room: id, seatsVersion: entry.state.seats.version, entered: entered, matched: entry.state.spec.services.isEmpty ? nil : entry.mySeat.map(entry.matched.contains) ?? false, flows: flows, links: links)
    }

    /// Each other seat's path as this device knows it. A guest reaches everyone through the host,
    /// and Burrow tells it that path as its own seat's, so it counts as the link to the host's
    /// seat unless the host's own entry carries one.
    static func links(_ entry: Entry) -> [RoomDiagnostics.Link] {
        let seats = entry.state.seats
        let hostSeat = seats.seats.first { $0.person == entry.state.host }?.number
        var links: [Int: RoomDiagnostics.Link] = [:]
        for (peer, path) in entry.paths {
            guard let seat = seats.seat(of: PotooInterface.DeviceID(peer.device.description))?.number, seat == entry.mySeat, !entry.state.isHost, let hostSeat else { continue }
            links[hostSeat] = link(hostSeat, path)
        }
        for (peer, path) in entry.paths {
            guard let seat = seats.seat(of: PotooInterface.DeviceID(peer.device.description))?.number, seat != entry.mySeat else { continue }
            links[seat] = link(seat, path)
        }
        return links.values.sorted { $0.seat < $1.seat }
    }

    private static func link(_ seat: Int, _ path: BurrowCore.NetworkPath) -> RoomDiagnostics.Link {
        RoomDiagnostics.Link(seat: seat, route: path.route == .direct ? .direct : .relay, latency: path.latency)
    }

    public func remove(seat number: Int, from id: PotooInterface.RoomID) async throws(Reason) {
        guard let entry = rooms[id] else { throw .notFound }
        guard entry.state.isHost else { throw .notHost }
        guard number != Self.hostSeat, let seat = entry.state.seats.seat(number), let peer = BurrowLink.peer(of: seat) else { throw .notFound }
        await unseat(number, in: id)
        afterward("remove", room: id) { await entry.hosted?.remove(peer) }
    }

    public func block(seat number: Int, in id: PotooInterface.RoomID) async throws(Reason) {
        guard let entry = rooms[id], number != entry.mySeat, let seat = entry.state.seats.seat(number) else { throw .notFound }
        if entry.state.isHost {
            if let peer = BurrowLink.peer(of: seat) { rooms[id]?.blocked.insert(peer.person) }
            try await remove(seat: number, from: id)
            return
        }
        rooms[id]?.blockedSeats.insert(number)
        if let peer = BurrowLink.peer(of: seat) { await entry.room.block(peer) }
        hub.send(.state(id))
    }

    func asked(_ request: BurrowCore.JoinRequest, in id: PotooInterface.RoomID) {
        guard rooms[id] != nil else { return }
        rooms[id]?.requests[request.id] = request
        rooms[id]?.state.requests.append(PotooInterface.JoinRequest(id: request.id, guest: Self.person(request.guest.person), requested: Date()))
        hub.send(.state(id))
    }

    public func approve(_ request: PotooInterface.JoinRequest, in id: PotooInterface.RoomID) async throws(Reason) {
        guard let room = rooms[id]?.hosted as? any PublicRoomHost, let asked = rooms[id]?.requests.removeValue(forKey: request.id) else { throw .notFound }
        rooms[id]?.state.requests.removeAll { $0.id == request.id }
        do {
            try await room.approve(asked)
        } catch {
            throw Reason(error)
        }
        hub.send(.state(id))
    }

    public func deny(_ request: PotooInterface.JoinRequest, in id: PotooInterface.RoomID) async throws(Reason) {
        guard let room = rooms[id]?.hosted as? any PublicRoomHost, let asked = rooms[id]?.requests.removeValue(forKey: request.id) else { throw .notFound }
        rooms[id]?.state.requests.removeAll { $0.id == request.id }
        await room.deny(asked)
        hub.send(.state(id))
    }

    public func setAccess(_ access: PotooInterface.RoomAccess, of id: PotooInterface.RoomID) async throws(Reason) {
        guard let room = rooms[id]?.hosted as? any BurrowCore.FriendRoom else { throw .notHost }
        do {
            try await room.setAccess(BurrowCore.RoomAccess(access))
        } catch {
            throw Reason(error)
        }
        rooms[id]?.state.kind = .friends(access)
        rooms[id]?.state.spec.access = access
        hub.send(.state(id))
        await showRoom()
    }

    public func renewTicket(of id: PotooInterface.RoomID) async throws(Reason) -> RoomPass {
        guard let entry = rooms[id], let room = entry.hosted as? any BurrowCore.FriendRoom else { throw .notHost }
        let ticket: RoomTicket
        do {
            ticket = try await room.renewTicket()
        } catch {
            throw Reason(error)
        }
        let pass = pass(for: entry.state, ticket: ticket)
        rooms[id]?.state.pass = pass
        hub.send(.state(id))
        await showRoom()
        return pass
    }

    public func setCapacity(_ capacity: Int, of id: PotooInterface.RoomID) async throws(Reason) {
        guard let room = rooms[id]?.hosted, capacity >= 2 else { throw .notHost }
        do {
            try await room.setGuestLimit(capacity - 1)
        } catch {
            throw Reason(error)
        }
        rooms[id]?.state.spec.capacity = capacity
        if let table = rooms[id]?.state.seats { await publish(SeatTable(room: id, version: table.version + 1, seats: table.seats), in: id) }
    }
}
