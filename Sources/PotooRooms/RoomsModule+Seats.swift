import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface

extension RoomsModule {
    func received(_ packet: RoomPacket, in id: RoomRef) async {
        guard let entry = rooms[id], let frame = RoomFrame(packet.bytes) else { return }
        let sender = entry.sender(of: packet)
        guard case .notice(let notice) = frame else {
            if let sender, !entry.blocked.contains(packet.from.person) { await entry.network.received(frame, from: sender) }
            return
        }
        switch notice {
        case .request(let account, let name, let slot, let compatibility):
            guard entry.state.isHost else { return }
            await seat(packet.from, account: account, name: name, slot: slot, compatibility: compatibility, in: id)
        case .seated(let seat):
            guard !entry.state.isHost, sender == Self.hostSeat else { return }
            rooms[id]?.state.seat = seat
            answer(.success(seat), in: id)
        case .refused(let reason):
            guard !entry.state.isHost, sender == Self.hostSeat else { return }
            answer(.failure(reason), in: id)
        case .table(let table, let services, let capacity):
            guard !entry.state.isHost, sender == Self.hostSeat, table.version > entry.state.seats.version else { return }
            rooms[id]?.state.services = services
            rooms[id]?.state.capacity = capacity
            await publish(table, in: id)
            if let seat = rooms[id]?.state.seat { answer(.success(seat), in: id) }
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
        case .friends(let friends):
            guard entry.state.isHost, entry.state.kind == .friends, let account = sender.flatMap({ entry.state.seats.seat($0) })?.account else { return }
            await server.setFriends(friends, of: account)
        case .kept(let record):
            guard sender == Self.hostSeat else { return }
            await told(record, in: id)
        case .say(let line, let body):
            guard entry.state.isHost, let sender else { return }
            asked(toSay: body, as: line, by: sender, in: id)
        case .said(let line):
            guard !entry.state.isHost, sender == Self.hostSeat else { return }
            told(line, in: id)
        case .connected(let isConnected):
            guard entry.state.isHost, let sender else { return }
            await note(sender, isPlaying: isConnected, in: id)
        case .playing(let seats):
            guard !entry.state.isHost, sender == Self.hostSeat, seats != entry.state.playing else { return }
            rooms[id]?.state.playing = seats
            hub.send(.state(id))
        case .talks(let isIn):
            guard entry.state.isHost, let sender else { return }
            await note(sender, isInVoice: isIn, in: id)
        case .talkers(let seats):
            guard !entry.state.isHost, sender == Self.hostSeat, seats != entry.state.talkers else { return }
            rooms[id]?.state.talkers = seats
            hub.send(.state(id))
        }
    }

    func tellConnected(in id: RoomRef) async {
        guard let entry = rooms[id], let seat = entry.state.seat else { return }
        let isConnected = !entry.sessions.isEmpty
        if entry.state.isHost {
            await note(seat, isPlaying: isConnected, in: id)
        } else {
            await tell(.connected, in: id)
        }
    }

    func tellVoice(isIn: Bool, in id: RoomRef) async {
        rooms[id]?.isInVoice = isIn
        guard let entry = rooms[id], let seat = entry.state.seat else { return }
        if entry.state.isHost {
            await note(seat, isInVoice: isIn, in: id)
        } else {
            await tell(.voice, in: id)
        }
    }

    /// Tells the others where something stands, and again until it went out.
    private func tell(_ told: Told, in id: RoomRef) async {
        guard await !send(told, in: id), rooms[id]?.untold.insert(told).inserted == true else { return }
        Self.log.problem("notice room=\(id.rawValue) told=\(told) phase=not-sent")
        rooms[id]?.tasks.append(Task { [weak self, repeatWait] in
            while (try? await Task.sleep(for: repeatWait)) != nil {
                guard await self?.tellAgain(told, in: id) == false else { return }
            }
        })
    }

    private func tellAgain(_ told: Told, in id: RoomRef) async -> Bool {
        guard rooms[id]?.untold.contains(told) == true else { return true }
        return await send(told, in: id)
    }

    private func send(_ told: Told, in id: RoomRef) async -> Bool {
        guard let entry = rooms[id], let notice = Self.notice(told, of: entry) else { return true }
        do {
            try await entry.link.send(.notice(notice), to: entry.state.isHost ? nil : Self.hostSeat)
            rooms[id]?.untold.remove(told)
            return true
        } catch {
            return false
        }
    }

    private static func notice(_ told: Told, of entry: Entry) -> RoomNotice? {
        switch told {
        case .table: entry.state.capacity.map { .table(entry.state.seats, services: entry.state.services, capacity: $0) }
        case .playing: .playing(entry.state.playing)
        case .talkers: .talkers(entry.state.talkers)
        case .connected: .connected(!entry.sessions.isEmpty)
        case .voice: .talks(entry.isInVoice)
        }
    }

    private func note(_ seat: Int, isInVoice: Bool, in id: RoomRef) async {
        guard let before = rooms[id]?.state.talkers, before.contains(seat) != isInVoice else { return }
        if isInVoice { rooms[id]?.state.talkers.insert(seat) } else { rooms[id]?.state.talkers.remove(seat) }
        hub.send(.state(id))
        await tell(.talkers, in: id)
    }

    private func note(_ seat: Int, isPlaying: Bool, in id: RoomRef) async {
        guard let before = rooms[id]?.state.playing, before.contains(seat) != isPlaying else { return }
        if isPlaying { rooms[id]?.state.playing.insert(seat) } else { rooms[id]?.state.playing.remove(seat) }
        hub.send(.state(id))
        await tell(.playing, in: id)
    }

    func receivedDatagram(_ packet: RoomPacket, in id: RoomRef) async {
        guard let entry = rooms[id], let datagram = RoomDatagram(packet.bytes) else { return }
        guard let sender = entry.sender(of: packet), !entry.blocked.contains(packet.from.person) else { return }
        await entry.network.received(datagram, from: sender)
    }

    private func seat(_ guest: PeerDevice, account: String, name: String, slot: Int, compatibility: RoomCompatibility, in id: RoomRef) async {
        guard let entry = rooms[id], let host = entry.host, let capacity = entry.state.capacity else { return }
        let refuse = { (reason: Reason) async in _ = try? await entry.link.send(.notice(.refused(reason)), to: RoomRecipient.member(guest)) }
        guard !entry.state.isClosed else { return await refuse(.roomClosed) }
        guard !entry.blocked.contains(guest.person) else { return await refuse(.roomNotAllowed) }
        if let mismatch = compatibility.mismatch(with: entry.state.compatibility) { return await refuse(mismatch) }
        guard await isOwnAccount(account, of: guest, in: entry) else { return await refuse(.roomNotAllowed) }
        let device = DeviceRef(guest.device)
        let taken = Set(entry.state.seats.seats.map(\.number))
        let number = entry.state.seats.seat(of: device)?.number ?? (2...RoomAddresses.highestSeat).first { !taken.contains($0) }!
        guard taken.contains(number) || taken.count < capacity else { return await refuse(.roomFull) }
        let seat = Seat(number: number, person: PersonRef(guest.person), device: device, userSlot: UserSlot(rawValue: slot) ?? .primary, account: account, name: name)
        rooms[id]?.state.playing.remove(number)
        rooms[id]?.state.talkers.remove(number)
        try? await place(seat, in: id)
        try? await rooms[id]?.link.send(.notice(.seated(number)), to: number)
        rooms[id]?.host?.present.insert(guest)
        await deliver(to: number, in: id)
    }

    func place(_ seat: Seat, in id: RoomRef) async throws(Reason) {
        guard var table = rooms[id]?.state.seats else { throw .roomClosed }
        table.seats.removeAll { $0.number == seat.number || $0.device == seat.device }
        table.seats.append(seat)
        table.seats.sort { $0.number < $1.number }
        table.version += 1
        await publish(table, in: id)
    }

    func unseat(_ number: Int, in id: RoomRef) async {
        guard var table = rooms[id]?.state.seats, table.seat(number) != nil else { return }
        table.seats.removeAll { $0.number == number }
        table.version += 1
        await publish(table, in: id)
    }

    func publish(_ table: SeatTable, in id: RoomRef) async {
        guard let entry = rooms[id] else { return }
        rooms[id]?.state.seats = table
        rooms[id]?.state.playing.formIntersection(table.seats.map(\.number))
        rooms[id]?.state.talkers.formIntersection(table.seats.map(\.number))
        entry.link.update(table, hostSeat: Self.hostSeat)
        noteSeats(since: entry.state.seats, in: id)
        if entry.state.isHost {
            await tell(.table, in: id)
            await tell(.playing, in: id)
            await tell(.talkers, in: id)
            await editInvites(of: id)
        }
        for session in entry.sessions.values { try? await session.send(.seats(table)) }
        logRoutes(in: id)
        hub.send(.state(id))
        if entry.state.isHost { await showRoom() }
    }

    func members(_ members: [RoomMember], in id: RoomRef) async {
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
        guard let host = entry.host else { return }
        let now = Set(members.filter { !$0.isHost }.map(\.peer))
        let gone = host.present.subtracting(now)
        rooms[id]?.host?.present = now
        for peer in gone {
            if let number = entry.state.seats.seat(of: DeviceRef(peer.device))?.number { await unseat(number, in: id) }
        }
    }

    private func logRoutes(in id: RoomRef) {
        guard let entry = rooms[id] else { return }
        for link in Self.links(entry) where entry.loggedRoutes[link.seat] != link.route {
            let first = entry.loggedRoutes[link.seat] == nil
            rooms[id]?.loggedRoutes[link.seat] = link.route
            Self.log.note("path room=\(id.rawValue) seat=\(link.seat) route=\(link.route) latency-ms=\(link.latency.map { String($0.milliseconds) } ?? "-")\(first ? " first" : "")")
        }
    }

    private func logQuiet(_ heard: [Int: Int], in id: RoomRef) {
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

    func tellHeard(in id: RoomRef) async {
        guard let entry = rooms[id], let seat = entry.state.seat else { return }
        let heard = await entry.network.heard
        logQuiet(heard, in: id)
        let matched = entry.state.isHost && !entry.state.services.isEmpty ? await matchedSeats(in: entry) : entry.matched
        guard heard != entry.flows[seat] || matched != entry.matched else { return }
        rooms[id]?.flows[seat] = heard
        rooms[id]?.matched = matched
        try? await entry.link.send(.notice(.heard(seat: seat, from: heard, matched: matched)), to: nil)
        hub.send(.diagnostics(id))
    }

    private func matchedSeats(in entry: Entry) async -> Set<Int> {
        let players = await server.matched()
        return Set(entry.state.seats.seats.filter { players.contains(.account($0.account)) || players.contains(.address(RoomAddresses.address(of: $0.number))) }.map(\.number))
    }

    public func diagnostics(of id: RoomRef) async -> RoomDiagnostics? {
        guard let entry = rooms[id] else { return nil }
        var heard = entry.flows
        if let seat = entry.state.seat { heard[seat] = await entry.network.heard }
        let flows = heard.flatMap { to, from in from.map { RoomDiagnostics.Flow(from: $0.key, to: to, packets: $0.value) } }.sorted { ($0.from, $0.to) < ($1.from, $1.to) }
        let entered = entry.state.seat.map { entry.state.seats.seat($0) != nil } ?? false
        let links = Self.links(entry)
        return RoomDiagnostics(room: id, seatsVersion: entry.state.seats.version, entered: entered, matched: entry.state.services.isEmpty ? nil : entry.state.seat.map(entry.matched.contains) ?? false, flows: flows, links: links)
    }

    /// A guest reaches everyone through the host, and Burrow tells it that path as its own seat's,
    /// so it counts as the link to the host's seat.
    static func links(_ entry: Entry) -> [RoomDiagnostics.Link] {
        let seats = entry.state.seats
        let hostSeat = seats.seats.first { $0.person == entry.state.host }?.number
        var links: [Int: RoomDiagnostics.Link] = [:]
        for (peer, path) in entry.paths {
            guard let seat = seats.seat(of: DeviceRef(peer.device))?.number, seat == entry.state.seat, !entry.state.isHost, let hostSeat else { continue }
            links[hostSeat] = link(hostSeat, path)
        }
        for (peer, path) in entry.paths {
            guard let seat = seats.seat(of: DeviceRef(peer.device))?.number, seat != entry.state.seat else { continue }
            links[seat] = link(seat, path)
        }
        return links.values.sorted { $0.seat < $1.seat }
    }

    private static func link(_ seat: Int, _ path: BurrowCore.NetworkPath) -> RoomDiagnostics.Link {
        RoomDiagnostics.Link(seat: seat, route: path.route == .direct ? .direct : .relay, latency: path.latency)
    }

    public func remove(seat number: Int, from id: RoomRef) async throws(Reason) {
        guard let entry = rooms[id] else { throw .notFound }
        guard let host = entry.host else { throw .notHost }
        guard number != Self.hostSeat, let seat = entry.state.seats.seat(number), let peer = BurrowLink.peer(of: seat) else { throw .notFound }
        await unseat(number, in: id)
        afterward("remove", room: id) { await host.room.remove(peer) }
    }

    public func silence(seat number: Int, _ isSilenced: Bool, in id: RoomRef) async throws(Reason) {
        guard let entry = rooms[id] else { throw .notFound }
        guard let host = entry.host else { throw .notHost }
        guard number != Self.hostSeat, let seat = entry.state.seats.seat(number), let peer = BurrowLink.peer(of: seat) else { throw .notFound }
        await host.room.silence(peer, isSilenced)
    }

    public func block(seat number: Int, in id: RoomRef) async throws(Reason) {
        guard let entry = rooms[id], number != entry.state.seat, let seat = entry.state.seats.seat(number), let peer = BurrowLink.peer(of: seat) else { throw .notFound }
        rooms[id]?.blocked.insert(peer.person)
        switch entry.role {
        case .host:
            try await remove(seat: number, from: id)
        case .guest(let guest):
            await guest.room.block(peer)
            hub.send(.state(id))
            hub.send(.chat(id))
        }
    }

    func asked(_ request: BurrowCore.JoinRequest, in id: RoomRef) {
        guard rooms[id]?.host != nil else { return }
        rooms[id]?.host?.requests[request.id] = request
        rooms[id]?.state.hosting?.requests.append(PotooInterface.JoinRequest(id: request.id, guest: PersonRef(request.guest.person), requested: Date()))
        hub.send(.state(id))
    }

    public func approve(_ request: PotooInterface.JoinRequest, in id: RoomRef) async throws(Reason) {
        guard let room = rooms[id]?.host?.room as? any PublicRoomHost, let asked = rooms[id]?.host?.requests.removeValue(forKey: request.id) else { throw .notFound }
        rooms[id]?.state.hosting?.requests.removeAll { $0.id == request.id }
        do {
            try await room.approve(asked)
        } catch {
            throw Reason(error)
        }
        hub.send(.state(id))
    }

    public func deny(_ request: PotooInterface.JoinRequest, in id: RoomRef) async throws(Reason) {
        guard let room = rooms[id]?.host?.room as? any PublicRoomHost, let asked = rooms[id]?.host?.requests.removeValue(forKey: request.id) else { throw .notFound }
        rooms[id]?.state.hosting?.requests.removeAll { $0.id == request.id }
        await room.deny(asked)
        hub.send(.state(id))
    }

    public func setAccess(_ access: PotooInterface.RoomAccess, of id: RoomRef) async throws(Reason) {
        guard let room = rooms[id]?.host?.room as? any BurrowCore.FriendRoom else { throw .notHost }
        do {
            try await room.setAccess(BurrowCore.RoomAccess(access))
        } catch {
            throw Reason(error)
        }
        rooms[id]?.state.hosting?.access = access
        hub.send(.state(id))
        await showRoom()
    }

    public func renewTicket(of id: RoomRef) async throws(Reason) -> RoomPass {
        guard let entry = rooms[id], let room = entry.host?.room as? any BurrowCore.FriendRoom else { throw .notHost }
        let ticket: RoomTicket
        do {
            ticket = try await room.renewTicket()
        } catch {
            throw Reason(error)
        }
        let pass = pass(for: entry.state, ticket: ticket)
        rooms[id]?.state.hosting?.pass = pass
        hub.send(.state(id))
        await showRoom()
        return pass
    }

    public func setCapacity(_ capacity: Int, of id: RoomRef) async throws(Reason) {
        guard let room = rooms[id]?.host?.room, capacity >= 2 else { throw .notHost }
        do {
            try await room.setGuestLimit(capacity - 1)
        } catch {
            throw Reason(error)
        }
        rooms[id]?.state.capacity = capacity
        if let table = rooms[id]?.state.seats { await publish(SeatTable(room: id, version: table.version + 1, seats: table.seats), in: id) }
    }
}
