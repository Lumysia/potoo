import BurrowCore
import Foundation
import Observation
import PotooInterface

extension RoomsModule {
    func keepRecords(of title: TitleID, in id: RoomRef) async -> Task<Void, Never> {
        let changes = server.kept()
        let known = await records.known(of: title)
        await server.keep(known)
        Self.log.note("records room=\(id.rawValue) phase=given count=\(known.count)")
        return Task { [weak self] in
            for await change in changes { await self?.changed(change, in: id) }
        }
    }

    func offerRecords(as account: String, in id: RoomRef) async {
        guard let entry = rooms[id], entry.state.kind == .friends, !entry.state.services.isEmpty else { return }
        let own = await records.own(of: entry.state.title, account: account)
        guard !own.isEmpty else { return }
        _ = try? await entry.link.send(.notice(.records(own)), to: Self.hostSeat)
    }

    func offered(_ records: [KeptRecord], by seat: Int, in id: RoomRef) async {
        guard let entry = rooms[id], entry.state.isHost, entry.state.kind == .friends, let account = entry.state.seats.seat(seat)?.account else { return }
        await server.keep(records.filter { $0.account == account && $0.value != nil })
    }

    func isOwnAccount(_ account: String, of guest: PeerDevice, in entry: Entry) async -> Bool {
        guard entry.state.kind == .friends else { return true }
        if await records.isAccount(account, of: guest.person, in: entry.state.title) { return true }
        Self.log.problem("seat room=\(entry.state.id.rawValue) phase=refused reason=another-account")
        return false
    }

    func followScores(in id: RoomRef, of title: TitleID) -> Task<Void, Never> {
        let shows = records.showsScores(in: title)
        return Task { [weak self] in
            for await shown in shows { await self?.showOwnScoresOnly(!shown, in: id) }
        }
    }

    private func showOwnScoresOnly(_ ownOnly: Bool, in id: RoomRef) async {
        guard let entry = rooms[id], let seat = entry.state.seat.flatMap({ entry.state.seats.seat($0) }) else { return }
        if entry.state.isHost {
            await server.showOwnScoresOnly(ownOnly, account: seat.account)
        } else {
            _ = try? await entry.link.send(.notice(.ownScoresOnly(ownOnly)), to: Self.hostSeat)
        }
    }

    func followFriends(in id: RoomRef) -> Task<Void, Never>? {
        guard let directory = parts?.directory else { return nil }
        return Task { @MainActor [weak self] in
            var last: Set<PersonID>?
            for await friends in Observations({ Set(directory.friends.map(\.id)) }) where friends != last {
                last = friends
                await self?.tellFriends(friends, in: id)
            }
        }
    }

    private func tellFriends(_ friends: Set<PersonID>, in id: RoomRef) async {
        guard let title = rooms[id]?.state.title else { return }
        let accounts = await records.accounts(of: friends, in: title)
        guard let entry = rooms[id], let seat = entry.state.seat.flatMap({ entry.state.seats.seat($0) }) else { return }
        if entry.state.isHost {
            await server.setFriends(accounts, of: seat.account)
        } else {
            _ = try? await entry.link.send(.notice(.friends(accounts)), to: Self.hostSeat)
        }
    }

    private func changed(_ record: KeptRecord, in id: RoomRef) async {
        guard let entry = rooms[id] else { return }
        guard let seat = entry.state.seats.seats.first(where: { $0.account == record.account }) else { return hold(record, in: id) }
        if seat.number == entry.state.seat {
            await store(record, in: entry)
        } else {
            await tell(record, to: seat.number, in: id)
        }
    }

    private func tell(_ record: KeptRecord, to seat: Int, in id: RoomRef) async {
        do {
            try await rooms[id]?.link.send(.notice(.kept(record)), to: seat)
        } catch {
            hold(record, in: id)
        }
    }

    private func hold(_ record: KeptRecord, in id: RoomRef) {
        rooms[id]?.host?.undelivered[record.account, default: [:]][record.key] = record
        Self.log.note("records room=\(id.rawValue) phase=held")
    }

    func deliver(to seat: Int, in id: RoomRef) async {
        guard let account = rooms[id]?.state.seats.seat(seat)?.account, let held = rooms[id]?.host?.undelivered.removeValue(forKey: account) else { return }
        for record in held.values { await tell(record, to: seat, in: id) }
    }

    func told(_ record: KeptRecord, in id: RoomRef) async {
        guard let entry = rooms[id], !entry.state.isHost, entry.state.kind == .friends,
              let mine = entry.state.seat.flatMap({ entry.state.seats.seat($0) }), mine.account == record.account else { return }
        await store(record, in: entry)
    }

    private func store(_ record: KeptRecord, in entry: Entry) async {
        await records.store(record, of: entry.state.title, session: entry.sessions.keys.first)
    }
}
