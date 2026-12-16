import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface

/// The games' own online records (scores, board entries, stored documents) outlive a room:
/// each player's device writes its player's records into that person's Burrow records, which
/// friends read, and whoever hosts the next room gives its server its own and its friends'.
/// A public room keeps none: its players sit under accounts made for that room only.
extension RoomsModule {
    static let gameRecords = LatestRecords<String, GameRecord>(GameRecord.self)

    /// The host gives its room server what it and its friends hold for the game and listens for
    /// what the games change.
    func keepRecords(of title: TitleID, in id: PotooInterface.RoomID) async -> Task<Void, Never> {
        let changes = server.kept()
        let known = await knownRecords(of: title)
        await server.keep(known)
        Self.log.note("records room=\(id.rawValue) phase=given count=\(known.count)")
        return Task { [weak self] in
            for await change in changes { await self?.changed(change, in: id) }
        }
    }

    /// A guest hands the host its own records, which the host has only as a friend.
    func offerRecords(as account: String, in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id], case .friends = entry.state.kind, !entry.state.spec.services.isEmpty else { return }
        let own = await ownRecords(of: entry.state.spec.title).filter { $0.account == account }
        guard !own.isEmpty else { return }
        _ = try? await entry.link.send(.notice(.records(own)), to: Self.hostSeat)
    }

    func offered(_ records: [KeptRecord], by seat: Int, in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id], entry.state.isHost, case .friends = entry.state.kind, let account = entry.state.seats.seat(seat)?.account else { return }
        await server.keep(records.filter { $0.account == account && $0.value != nil })
    }

    /// A record changed on the host's server: its player's device stores it.
    private func changed(_ record: KeptRecord, in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id], let seat = entry.state.seats.seats.first(where: { $0.account == record.account }) else { return }
        if seat.number == entry.mySeat {
            await store(record, of: entry.state.spec.title)
        } else {
            _ = try? await entry.link.send(.notice(.kept(record)), to: seat.number)
        }
    }

    func told(_ record: KeptRecord, in id: PotooInterface.RoomID) async {
        guard let entry = rooms[id], !entry.state.isHost, case .friends = entry.state.kind,
              let mine = entry.mySeat.flatMap({ entry.state.seats.seat($0) }), mine.account == record.account else { return }
        await store(record, of: entry.state.spec.title)
    }

    private func store(_ record: KeptRecord, of title: TitleID) async {
        guard let data = parts?.data else { return }
        let stored = record.value.map { GameRecord(title: title, account: record.account, key: record.key, value: $0) }
        do {
            try await data.set(stored, for: GameRecord.recordKey(title: title, account: record.account, key: record.key), in: Self.gameRecords)
        } catch {
            Self.log.problem("records phase=store bytes=\(record.value?.count ?? 0) reason=\(Reason(error).code)")
        }
    }

    private func ownRecords(of title: TitleID) async -> [KeptRecord] {
        guard let data = parts?.data else { return [] }
        return ((try? await data.values(in: Self.gameRecords)) ?? [:]).values.filter { $0.title == title }.map(\.kept)
    }

    private func knownRecords(of title: TitleID) async -> [KeptRecord] {
        guard let parts else { return [] }
        var known = await ownRecords(of: title)
        for friend in await MainActor.run(body: { parts.directory.friends.map(\.id) }) {
            let shared = (try? await parts.data.of(friend).values(in: Self.gameRecords)) ?? [:]
            known += shared.values.filter { $0.title == title }.map(\.kept)
        }
        return known
    }
}
