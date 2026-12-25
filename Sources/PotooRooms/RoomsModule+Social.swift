import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface

extension RoomsModule {
    public func invite(_ chat: InviteChat, to id: RoomRef) async throws(Reason) -> RoomInvite {
        guard let entry = rooms[id], let pass = entry.state.hosting?.pass else { throw .notHost }
        guard let scope = Self.scope(of: chat) else { throw .notFound }
        let invite = RoomInvite(pass: pass, expires: Date().addingTimeInterval(Self.inviteLife), state: Self.inviteState(of: entry.state))
        let conversations = try connected().conversations
        let message: MessageID
        do {
            message = try await conversations.send(Draft(try Self.content(invite)), to: scope)
        } catch {
            throw Reason(error)
        }
        rooms[id]?.host?.invites[message] = invite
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

    /// An invitation past its time needs no edit; its readers see that for themselves.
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

    func editInvites(of id: RoomRef) async {
        guard let entry = rooms[id], let host = entry.host else { return }
        for (message, var invite) in host.invites {
            let state = Self.inviteState(of: entry.state)
            guard invite.state != state, let content = try? Self.content(invite.updating(state)) else { continue }
            invite.state = state
            guard let parts, (try? await parts.conversations.edit(message, to: content)) != nil else { continue }
            rooms[id]?.host?.invites[message] = invite
        }
    }

    static func editedInvites(_ invites: [MessageID: RoomInvite], for state: RoomInvite.State) -> [(MessageID, MessageContent)] {
        invites.compactMap { message, invite in
            guard invite.state != state, let content = try? content(invite.updating(state)) else { return nil }
            return (message, content)
        }
    }

    static func scope(of chat: InviteChat) -> Scope? {
        switch chat {
        case .person(let person): PersonID(person).map { .pair($0) }
        case .group(let group): GroupID(group).map { .group($0) }
        }
    }

    static func inviteState(of state: RoomState) -> RoomInvite.State {
        guard !state.isClosed, let capacity = state.capacity else { return .closed }
        if state.seats.seats.count >= capacity { return .full }
        return .open(players: state.seats.seats.count, capacity: capacity)
    }

    static func content(_ invite: RoomInvite) throws(Reason) -> MessageContent {
        .app(AppPayload(kind: KindName(RoomInvite.descriptor.name), version: UInt32(RoomInvite.descriptor.version), bytes: try Wire.encode(invite)))
    }

    public func availability(of pass: RoomPass) async -> Availability {
        if let state = rooms[pass.room]?.state, state.isHost {
            switch Self.inviteState(of: state) {
            case .closed: return .unavailable(.roomClosed)
            case .full: return .unavailable(.roomFull)
            case .open: return state.hosting?.pass?.ticket == pass.ticket ? .available : .unavailable(.roomNotAllowed)
            }
        }
        return .available
    }

    public func friendRooms() async -> [PotooInterface.FriendRoom] {
        guard let directory = parts?.directory, let me = parts?.me else { return [] }
        watchStatuses()
        watchTickets()
        let tickets = await MainActor.run { Self.tickets(in: directory) }
        let friends = statuses.compactMap { entry -> PotooInterface.FriendRoom? in
            guard entry.peer.person != me.person, let ticket = tickets[entry.peer.person] else { return nil }
            return Self.room(entry.value, of: entry.peer.person, ticket: ticket)
        }
        let own = ownRooms.compactMap { shared -> PotooInterface.FriendRoom? in
            guard let status = shared.status ?? statuses.first(where: { $0.value.room == shared.room })?.value else { return nil }
            return Self.room(status, of: me.person, ticket: shared.ticket)
        }
        return (friends + own).sorted { $0.since > $1.since }
    }

    private static func room(_ status: RoomStatus, of host: PersonID, ticket: Data) -> PotooInterface.FriendRoom {
        PotooInterface.FriendRoom(host: PersonRef(host), pass: RoomPass(status: status, ticket: ticket), phase: status.phase, players: status.players, capacity: status.capacity, since: status.since)
    }

    @MainActor
    static func tickets(in directory: FriendDirectory) -> [PersonID: Data] {
        Dictionary(directory.friends.compactMap { person -> (PersonID, Data)? in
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

    /// A friend's status and Burrow's ticket arrive in either order, so a change of a friend's
    /// presence refreshes the list too.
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
        ownRooms = list.filter { $0.peer.person == me.person && $0.peer != me }.map(\.value)
        hub.send(.friendRooms)
    }

    public func publicRooms(title: TitleID, compatibility: RoomCompatibility) async -> [PublicRoomListing] {
        let topics = PublicRoomDetails.topics(title: title, compatibility: compatibility)
        guard let parts else { return [] }
        if listingWatchers[topics] == nil {
            let rooms = parts.live.publicRooms(in: Self.topics(title, compatibility))
            listingWatchers[topics] = Task { [weak self] in
                for await list in rooms { await self?.listed(list, under: topics) }
            }
        }
        if listings[topics] == nil {
            let first = FirstAnswer<Void>()
            listingWaits[topics, default: []].append(first)
            _ = await first.outcome(within: .seconds(3), late: .roomUnreachable)
        }
        return (listings[topics] ?? []).compactMap { room in
            guard !hidden.contains(room.id.description), var details = try? Wire.decode(PublicRoomDetails.self, from: room.details) else { return nil }
            if let limit = room.guestLimit { details.openSeats = max(0, limit - room.guests) }
            return PublicRoomListing(id: room.id.description, details: details)
        }
    }

    private func listed(_ list: [PublicRoom], under topics: [String]) {
        listings[topics] = list
        listingWaits.removeValue(forKey: topics)?.forEach { $0.settle(.success(())) }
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
