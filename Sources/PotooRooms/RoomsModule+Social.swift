import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface

extension RoomsModule {
    public func invite(_ chat: InviteChat, to id: PotooInterface.RoomID) async throws(Reason) -> RoomInvite {
        guard let entry = rooms[id], entry.state.isHost, let pass = entry.state.pass else { throw .notHost }
        guard let scope = Self.scope(of: chat) else { throw .notFound }
        let invite = RoomInvite(pass: pass, expires: Date().addingTimeInterval(Self.inviteLife), state: Self.inviteState(of: entry.state))
        let conversations = try connected().conversations
        let message: MessageID
        do {
            message = try await conversations.send(Draft(try Self.content(invite)), to: scope)
        } catch {
            throw Reason(error)
        }
        rooms[id]?.invites[message] = invite
        Self.keepingInvites("sent") { () throws(Reason) in try sentInvites?.add(SentInvites.Entry(message: message, invite: invite)) }
        return invite
    }

    static func keepingInvites(_ phase: String, _ change: () throws(Reason) -> Void) {
        do throws(Reason) {
            try change()
        } catch {
            log.problem("invites phase=\(phase) reason=\(error.code)")
        }
    }

    /// Closes the invitations of rooms this device no longer hosts: those a room left open when
    /// the app ended under it. One that can't be edited now waits for the next start; one past
    /// its time needs no edit, its readers see that for themselves.
    func closeLeftInvites() async {
        guard let sentInvites, let parts else { return }
        do throws(Reason) {
            try sentInvites.remove(await closeInvites(try sentInvites.read(), through: parts))
        } catch {
            Self.log.problem("invites phase=closed-left reason=\(error.code)")
        }
    }

    private func closeInvites(_ entries: [SentInvites.Entry], through parts: Parts) async -> Set<MessageID> {
        var done: Set<MessageID> = []
        for entry in entries where rooms[entry.invite.pass.room] == nil {
            if entry.invite.expires <= Date() {
                done.insert(entry.message)
            } else if let content = try? Self.content(entry.invite.updating(.closed)), (try? await parts.conversations.edit(entry.message, to: content)) != nil {
                done.insert(entry.message)
            }
        }
        if !done.isEmpty { Self.log.note("invites phase=closed-left count=\(done.count)") }
        return done
    }

    /// The host edits every invite it sent as the room fills or closes, so each copy shows the
    /// room as it is.
    func editInvites(of id: PotooInterface.RoomID) async {
        guard let entry = rooms[id] else { return }
        for (message, var invite) in entry.invites {
            let state = Self.inviteState(of: entry.state)
            guard invite.state != state, let content = try? Self.content(invite.updating(state)) else { continue }
            invite.state = state
            guard let parts, (try? await parts.conversations.edit(message, to: content)) != nil else { continue }
            rooms[id]?.invites[message] = invite
        }
    }

    static func editedInvites(of entry: Entry) -> [(MessageID, MessageContent)] {
        let state = inviteState(of: entry.state)
        return entry.invites.compactMap { message, invite in
            guard invite.state != state, let content = try? content(invite.updating(state)) else { return nil }
            return (message, content)
        }
    }

    static func scope(of chat: InviteChat) -> Scope? {
        switch chat {
        case .person(let person): BurrowCore.PersonID(person.rawValue).map { .pair($0) }
        case .group(let group): BurrowCore.GroupID(group.rawValue).map { .group($0) }
        }
    }

    static func inviteState(of state: RoomState) -> RoomInvite.State {
        if state.isClosed { return .closed }
        if state.seats.seats.count >= state.spec.capacity { return .full }
        return .open(players: state.seats.seats.count, capacity: state.spec.capacity)
    }

    static func content(_ invite: RoomInvite) throws(Reason) -> MessageContent {
        .app(AppPayload(kind: KindName(RoomInvite.descriptor.name), version: UInt32(RoomInvite.descriptor.version), bytes: try Wire.encode(invite)))
    }

    public func availability(of pass: RoomPass) async -> Availability {
        if let state = rooms[pass.room]?.state, state.isHost {
            switch Self.inviteState(of: state) {
            case .closed: return .unavailable(.roomClosed)
            case .full: return .unavailable(.roomFull)
            case .open: return state.pass?.ticket == pass.ticket ? .available : .unavailable(.roomNotAllowed)
            }
        }
        return .available
    }

    /// The rooms friends host, and those this person's other devices host: a friend's ticket comes
    /// with Burrow's presence for that friend, an own device's with the status that device publishes
    /// for its person alone. Rooms this device hosts are not listed.
    public func friendRooms(title: TitleID?) async -> [PotooInterface.FriendRoom] {
        guard let directory = parts?.directory, let me = parts?.me else { return [] }
        watchStatuses()
        watchTickets()
        let tickets = await MainActor.run { Self.tickets(in: directory) }
        return statuses.compactMap { entry -> PotooInterface.FriendRoom? in
            guard title == nil || entry.value.title == title, entry.peer != me else { return nil }
            let own = entry.peer.person == me.person
            guard let ticket = own ? ownTickets[entry.value.room] : tickets[entry.peer.person] else { return nil }
            let room = entry.value
            return PotooInterface.FriendRoom(host: Self.person(entry.peer.person), pass: RoomPass(status: room, ticket: ticket), phase: room.phase, players: room.players, capacity: room.capacity, since: room.since)
        }
        .sorted { $0.since > $1.since }
    }

    /// The room tickets Burrow puts into friends' presence, by friend.
    @MainActor
    static func tickets(in directory: FriendDirectory) -> [BurrowCore.PersonID: Data] {
        Dictionary(directory.friends.compactMap { person -> (BurrowCore.PersonID, Data)? in
            guard case .online(let activity) = person.presence, let ticket = activity?.room else { return nil }
            return (person.id, ticket.bytes)
        }, uniquingKeysWith: { first, _ in first })
    }

    private func watchStatuses() {
        guard statusWatcher == nil, let parts else { return }
        let entries = parts.data.entries(of: Self.roomStatus)
        statusWatcher = Task { [weak self] in
            for await list in entries { await self?.seen(list) }
        }
        let tickets = parts.data.entries(of: Self.roomTicket)
        ownTicketWatcher = Task { [weak self] in
            for await list in tickets { await self?.seenTickets(list) }
        }
    }

    /// A friend's room shows once both its status and Burrow's ticket arrived, in either order,
    /// so a change of a friend's presence, which carries the ticket, refreshes the list too.
    private func watchTickets() {
        guard ticketWatcher == nil, let parts else { return }
        let events = parts.events()
        ticketWatcher = Task { [weak self] in
            for await event in events {
                guard case .presenceChanged = event else { continue }
                self?.hub.send(.friendRooms)
            }
        }
    }

    private func seen(_ list: [StatusEntry<RoomStatus>]) {
        statuses = list
        hub.send(.friendRooms)
    }

    private func seenTickets(_ list: [StatusEntry<RoomTicketStatus>]) {
        guard let me = parts?.me else { return }
        ownTickets = Dictionary(list.filter { $0.peer.person == me.person && $0.peer != me }.map { ($0.value.room, $0.value.ticket) }, uniquingKeysWith: { first, _ in first })
        hub.send(.friendRooms)
    }

    public func publicRooms(title: TitleID, gameBuild: GameBuildID) async -> [PublicRoomListing] {
        let topic = PublicRoomDetails.topic(title: title, gameBuild: gameBuild)
        guard let parts else { return [] }
        if listingWatchers[topic] == nil {
            let rooms = parts.live.publicRooms(in: [Self.topic(title, gameBuild)])
            listingWatchers[topic] = Task { [weak self] in
                for await list in rooms { await self?.listed(list, under: topic) }
            }
        }
        for _ in 0..<30 where listings[topic] == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return (listings[topic] ?? []).compactMap { room in
            guard !hidden.contains(room.id.description), var details = try? Wire.decode(PublicRoomDetails.self, from: room.details) else { return nil }
            if let limit = room.guestLimit { details.openSeats = max(0, limit - room.guests) }
            return PublicRoomListing(id: room.id.description, details: details)
        }
    }

    private func listed(_ list: [PublicRoom], under topic: String) {
        listings[topic] = list
        hub.send(.publicRooms)
    }

    public func hide(_ listing: PublicRoomListing) async {
        hidden.insert(listing.id)
        hub.send(.publicRooms)
    }
}

extension RoomInvite {
    func updating(_ state: State) -> RoomInvite {
        var invite = self
        invite.state = state
        return invite
    }
}
