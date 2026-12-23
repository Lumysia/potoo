import BurrowCore
import Foundation
import PotooInterface

/// Whoever hosts a room gives its server the records `RecordsModule` keeps, and each player's
/// device stores what the game changes for its player. A public room keeps none: its players
/// sit under accounts made for that room only.
extension RoomsModule {
    /// The host gives its room server what it and its friends hold for the game and listens for
    /// what the games change.
    func keepRecords(of title: TitleID, in id: PotooInterface.RoomID) async -> Task<Void, Never> {
        let changes = server.kept()
        let known = await records.known(of: title)
        await server.keep(known)
        Self.log.note("records room=\(id.rawValue) phase=given count=\(known.count)")
        return Task { [weak self] in
            for await change in changes { await self?.changed(change, in: id) }
        }
    }

    /// A guest hands the host its own records, which the host may not have: a friend's device
    /// can be behind, and the guest may share none.
    func offerRecords(as account: String, in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id], case .friends = entry.state.kind, !entry.state.spec.services.isEmpty else { return }
        let own = await records.own(of: entry.state.spec.title, account: account)
        guard !own.isEmpty else { return }
        _ = try? await entry.link.send(.notice(.records(own)), to: Self.hostSeat)
    }

    func offered(_ records: [KeptRecord], by seat: Int, in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id], entry.state.isHost, case .friends = entry.state.kind, let account = entry.state.seats.seat(seat)?.account else { return }
        await server.keep(records.filter { $0.account == account && $0.value != nil })
    }

    /// Whether a guest sits down under the account its own person's game signs in with, since
    /// scores belong to accounts. A public room's guests are strangers under made-up ones.
    func isOwnAccount(_ account: String, of guest: PeerDevice, in entry: Entry) async -> Bool {
        guard case .friends = entry.state.kind else { return true }
        if await records.isAccount(account, of: guest.person, in: entry.state.spec.title) { return true }
        Self.log.problem("seat room=\(entry.state.id.rawValue) phase=refused reason=another-account")
        return false
    }

    /// Keeps the server's boards for this device's player to its own scores while the player
    /// hides scores: the host sets it, a guest asks the host to.
    func followScores(in id: PotooInterface.RoomID, of title: TitleID) -> Task<Void, Never> {
        let shows = records.showsScores(in: title)
        return Task { [weak self] in
            for await shown in shows { await self?.showOwnScoresOnly(!shown, in: id) }
        }
    }

    private func showOwnScoresOnly(_ ownOnly: Bool, in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id], let seat = entry.mySeat.flatMap({ entry.state.seats.seat($0) }) else { return }
        if entry.state.isHost {
            await server.showOwnScoresOnly(ownOnly, account: seat.account)
        } else {
            _ = try? await entry.link.send(.notice(.ownScoresOnly(ownOnly)), to: Self.hostSeat)
        }
    }

    /// A record changed on the host's server: its player's device stores it. One whose player
    /// has left waits for them to come back to the room.
    private func changed(_ record: KeptRecord, in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id] else { return }
        guard let seat = entry.state.seats.seats.first(where: { $0.account == record.account }) else { return hold(record, in: id) }
        if seat.number == entry.mySeat {
            await store(record, in: entry)
        } else {
            await tell(record, to: seat.number, in: id)
        }
    }

    private func tell(_ record: KeptRecord, to seat: Int, in id: PotooInterface.RoomID) async {
        do {
            try await rooms[id]?.link.send(.notice(.kept(record)), to: seat)
        } catch {
            hold(record, in: id)
        }
    }

    private func hold(_ record: KeptRecord, in id: PotooInterface.RoomID) {
        rooms[id]?.undelivered[record.account, default: [:]][record.key] = record
        Self.log.note("records room=\(id.rawValue) phase=held")
    }

    /// Sends a player who sat down again what changed while they were away.
    func deliver(to seat: Int, in id: PotooInterface.RoomID) async {
        guard let account = rooms[id]?.state.seats.seat(seat)?.account, let held = rooms[id]?.undelivered.removeValue(forKey: account) else { return }
        for record in held.values { await tell(record, to: seat, in: id) }
    }

    func told(_ record: KeptRecord, in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id], !entry.state.isHost, case .friends = entry.state.kind,
              let mine = entry.mySeat.flatMap({ entry.state.seats.seat($0) }), mine.account == record.account else { return }
        await store(record, in: entry)
    }

    private func store(_ record: KeptRecord, in entry: Entry) async {
        await records.store(record, of: entry.state.spec.title, session: entry.sessions.keys.first)
    }
}
