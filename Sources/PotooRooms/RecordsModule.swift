import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface

/// The games' own online records (scores, board entries, stored documents) outlive a room: each
/// player's device writes its player's into that person's Burrow records. Friends read them
/// while the person shares scores for the game; otherwise they sit in a kind only the person's
/// own devices read. This module is the one writer of both, and of what boards are called.
public actor RecordsModule: GameRecords {
    /// The account a game signs a person in with, which no one can take for somebody else.
    public typealias Accounts = @Sendable (TitleID, PotooInterface.PersonID) async -> String?

    static let shared = LatestRecords<String, GameRecord>(GameRecord.self)
    static let unshared = LatestRecords<String, Unshared<GameRecord>>(Unshared<GameRecord>.self)
    static let sharedLabels = LatestRecords<String, BoardLabel>(BoardLabel.self)
    static let unsharedLabels = LatestRecords<String, Unshared<BoardLabel>>(Unshared<BoardLabel>.self)
    static let log = Log("records")

    private struct Person {
        var data: AppData
        var directory: FriendDirectory
        var me: BurrowCore.PersonID
    }

    private let server: any RoomServer
    private let settings: any SettingsStore
    private let accounts: Accounts
    private var person: Person?
    private var following: [Task<Void, Never>] = []
    /// Writes go one at a time: a move reads both kinds and writes them over several steps, and a
    /// score stored in between would be undone.
    private let writing = Turns<Everything>()
    private let hub = EventHub<TitleID>()

    public init(server: any RoomServer, settings: any SettingsStore, accounts: @escaping Accounts) {
        self.server = server
        self.settings = settings
        self.accounts = accounts
    }

    /// Uses this person's records from now on, and keeps each where its game's sharing says.
    public func connect(_ data: AppData, directory: FriendDirectory, as me: BurrowCore.PersonID) {
        following.forEach { $0.cancel() }
        person = Person(data: data, directory: directory, me: me)
        let set = settings.changes()
        let mine = data.changes(in: Self.shared), kept = data.changes(in: Self.unshared)
        let named = data.changes(in: Self.sharedLabels), keptNames = data.changes(in: Self.unsharedLabels)
        let friends = data.others(changing: Self.shared), friendsNames = data.others(changing: Self.sharedLabels)
        following = [
            Task { [weak self] in
                await self?.placeAll()
                for await setting in set where setting == GameRecordSettings.shareScores { await self?.placeAll() }
            },
            Task { [weak self] in for await records in mine { await self?.changed(Set(records.values.map(\.title))) } },
            Task { [weak self] in for await records in kept { await self?.changed(Set(records.values.map(\.record.title))) } },
            Task { [weak self] in for await labels in named { await self?.changed(Set(labels.values.map(\.title))) } },
            Task { [weak self] in for await labels in keptNames { await self?.changed(Set(labels.values.map(\.record.title))) } },
            Task { [weak self] in for await friend in friends { await self?.friendChanged(friend) } },
            Task { [weak self] in for await friend in friendsNames { await self?.friendChanged(friend) } },
        ]
    }

    public func disconnect() {
        following.forEach { $0.cancel() }
        following = []
        person = nil
    }

    public nonisolated func changes() -> AsyncStream<TitleID> { hub.subscribe() }

    public func boards(of title: TitleID) async -> [ScoreBoard] {
        guard let person else { return [] }
        let me = RoomsModule.person(person.me)
        var scores: [(PotooInterface.PersonID, RecordedScore)] = []
        if let account = await accounts(title, me) {
            scores += await own(of: title).filter { $0.account == account }.compactMap { record in server.score(in: record.kept).map { (me, $0) } }
        }
        for (friend, records) in await friendsRecords(of: title) {
            scores += records.compactMap { record in server.score(in: record.kept).map { (friend, $0) } }
        }
        let labels = await labels(of: title)
        let ids = Set(scores.map(\.1.board)).union(labels.keys)
        return ids.map { id in
            let found = scores.filter { $0.1.board == id }
            let label = labels[id]
            var board = ScoreBoard(id: id, gameName: found.first?.1.name ?? label?.label.gameName ?? id, gameOrder: found.lazy.compactMap(\.1.order).first, label: label?.label, labelledBy: label?.person, scores: [])
            let isBetter: (BoardScore, BoardScore) -> Bool = board.order == .highestFirst ? { $0.value > $1.value } : { $0.value < $1.value }
            var best: [PotooInterface.PersonID: BoardScore] = [:]
            for (person, score) in found {
                let score = BoardScore(person: person, value: score.value, made: score.made)
                if best[person].map({ isBetter(score, $0) }) ?? true { best[person] = score }
            }
            board.scores = best.values.sorted { $0.value == $1.value ? $0.person.rawValue < $1.person.rawValue : isBetter($0, $1) }
            return board
        }.sorted { $0.gameName.compare($1.gameName, options: .numeric) == .orderedAscending }
    }

    public func stored(of title: TitleID) async -> StoredGameRecords? {
        let records = await own(of: title)
        guard !records.isEmpty else { return nil }
        return StoredGameRecords(count: records.count, bytes: records.reduce(0) { $0 + Int64($1.value.count) }, changed: records.compactMap(\.made).max())
    }

    public func delete(of title: TitleID) async throws(Reason) {
        let data = try connected().data
        try await writing.take(.everything) { () async throws(Reason) in
            do {
                for (key, record) in try await data.values(in: Self.shared) where record.title == title { try await data.set(nil, for: key, in: Self.shared) }
                for (key, record) in try await data.values(in: Self.unshared) where record.record.title == title { try await data.set(nil, for: key, in: Self.unshared) }
            } catch {
                throw Reason(error)
            }
            Self.log.note("delete title=\(title.rawValue)")
            hub.send(title)
        }
    }

    public func label(_ board: ScoreBoard.ID, of title: TitleID, name: String?, order: ScoreOrder?) async throws(Reason) {
        let data = try connected().data
        let known = await boards(of: title).first { $0.id == board }
        try await writing.take(.everything) { () async throws(Reason) in
            let shares = await shares(title)
            let key = BoardLabel.recordKey(title: title, board: board)
            let label = name == nil && order == nil ? nil : BoardLabel(title: title, board: board, gameName: known?.gameName, name: name, order: order)
            do {
                try await data.set(shares ? label : nil, for: key, in: Self.sharedLabels)
                try await data.set(shares ? nil : label.map(Unshared.init), for: key, in: Self.unsharedLabels)
            } catch {
                throw Reason(error)
            }
            hub.send(title)
        }
    }

    /// What the game's server on this device should hold: the person's records and their
    /// friends', each only under its own person's account.
    func known(of title: TitleID) async -> [KeptRecord] {
        await own(of: title).map(\.kept) + friendsRecords(of: title).flatMap { $0.1.map(\.kept) }
    }

    /// The person's own records under one account, shared or not.
    func own(of title: TitleID, account: String) async -> [KeptRecord] {
        await own(of: title).filter { $0.account == account }.map(\.kept)
    }

    /// Whether `account` is the one the game signs this person in with.
    func isAccount(_ account: String, of person: BurrowCore.PersonID, in title: TitleID) async -> Bool {
        await accounts(title, RoomsModule.person(person)) == account
    }

    func store(_ record: KeptRecord, of title: TitleID, session: SessionID?) async {
        guard let data = person?.data else { return }
        await writing.take(.everything) {
            let shares = await shares(title)
            let key = GameRecord.recordKey(title: title, account: record.account, key: record.key)
            let stored = record.value.map { GameRecord(title: title, account: record.account, key: record.key, value: $0, made: Date(), session: session) }
            do {
                try await data.set(shares ? stored : nil, for: key, in: Self.shared)
                try await data.set(shares ? nil : stored.map(Unshared.init), for: key, in: Self.unshared)
            } catch {
                Self.log.problem("phase=store bytes=\(record.value?.count ?? 0) reason=\(Reason(error).code)")
            }
        }
    }

    /// Whether the person sees scores in a game, now and each time that changes.
    nonisolated func showsScores(in title: TitleID) -> AsyncStream<Bool> {
        let (stream, shown) = AsyncStream.makeStream(of: Bool.self)
        let set = settings.changes()
        let following = Task { [settings] in
            var last = await settings.isOn(GameRecordSettings.showScores, for: title, otherwise: true)
            shown.yield(last)
            for await setting in set where setting == GameRecordSettings.showScores {
                let now = await settings.isOn(GameRecordSettings.showScores, for: title, otherwise: true)
                if now != last { shown.yield(now) }
                last = now
            }
            shown.finish()
        }
        shown.onTermination = { _ in following.cancel() }
        return stream
    }

    private func connected() throws(Reason) -> Person {
        guard let person else { throw .noOnlineIdentity }
        return person
    }

    private func shares(_ title: TitleID) async -> Bool {
        await settings.isOn(GameRecordSettings.shareScores, for: title, otherwise: true)
    }

    /// The person's records of a game. One may be in both kinds while it moves: the newer counts.
    private func own(of title: TitleID) async -> [GameRecord] {
        guard let data = person?.data else { return [] }
        let shared = await Self.read { try await data.values(in: Self.shared) }.values.filter { $0.title == title }
        let unshared = await Self.read { try await data.values(in: Self.unshared) }.values.map(\.record).filter { $0.title == title }
        return Dictionary((shared + unshared).map { ($0.recordKey, $0) }) { Self.isNewer($1.made, than: $0.made) ? $1 : $0 }.values.sorted { $0.recordKey < $1.recordKey }
    }

    private func friendsRecords(of title: TitleID) async -> [(PotooInterface.PersonID, [GameRecord])] {
        guard let person else { return [] }
        var found: [(PotooInterface.PersonID, [GameRecord])] = []
        for friend in await friends(of: person) {
            let id = RoomsModule.person(friend)
            let records = await Self.read { try await person.data.of(friend).values(in: Self.shared) }.values.filter { $0.title == title }
            guard !records.isEmpty, let account = await accounts(title, id) else { continue }
            let own = records.filter { $0.account == account }
            if own.count < records.count { Self.log.problem("phase=read left-out=\(records.count - own.count) reason=another-account") }
            if !own.isEmpty { found.append((id, own.sorted { $0.recordKey < $1.recordKey })) }
        }
        return found
    }

    /// Each board's label: the person's own, else the newest a friend gave it.
    private func labels(of title: TitleID) async -> [String: (label: BoardLabel, person: PotooInterface.PersonID)] {
        guard let person else { return [:] }
        var labels: [String: (label: BoardLabel, person: PotooInterface.PersonID)] = [:]
        func take(_ label: BoardLabel, from id: PotooInterface.PersonID) {
            if labels[label.board].map({ label.made > $0.label.made }) ?? true { labels[label.board] = (label, id) }
        }
        for friend in await friends(of: person) {
            let given = await Self.read { try await person.data.of(friend).values(in: Self.sharedLabels) }
            for label in given.values where label.title == title { take(label, from: RoomsModule.person(friend)) }
        }
        let shared = await Self.read { try await person.data.values(in: Self.sharedLabels) }.values
        let unshared = await Self.read { try await person.data.values(in: Self.unsharedLabels) }.values.map(\.record)
        let own = Dictionary((shared + unshared).filter { $0.title == title }.map { ($0.board, $0) }) { $1.made > $0.made ? $1 : $0 }
        for (board, label) in own { labels[board] = (label, RoomsModule.person(person.me)) }
        return labels
    }

    private static func read<Value>(_ values: () async throws -> [String: Value]) async -> [String: Value] {
        await log.attempt("read", values) ?? [:]
    }

    private func friends(of person: Person) async -> [BurrowCore.PersonID] {
        await MainActor.run { person.directory.friends.map(\.id) }
    }

    /// Moves every record and label to the kind its game's sharing says. A record is written
    /// where it goes before it leaves where it was, so a stop in between loses nothing.
    private func placeAll() async {
        guard let data = person?.data else { return }
        await writing.take(.everything) {
            do {
                try await place(in: data, shared: Self.shared, unshared: Self.unshared, title: \.title, made: \.made)
                try await place(in: data, shared: Self.sharedLabels, unshared: Self.unsharedLabels, title: \.title, made: \.made)
            } catch {
                Self.log.problem("phase=place reason=\(Reason(error).code)")
            }
        }
    }

    private func place<Record>(in data: AppData, shared: LatestRecords<String, Record>, unshared: LatestRecords<String, Unshared<Record>>, title: (Record) -> TitleID, made: (Record) -> Date?) async throws(BurrowError) {
        let open = try await data.values(in: shared), closed = try await data.values(in: unshared)
        var sharing: [TitleID: Bool] = [:]
        for key in Set(open.keys).union(closed.keys) {
            guard let record = open[key] ?? closed[key]?.record else { continue }
            let newest = closed[key].map { Self.isNewer(made($0.record), than: open[key].flatMap(made)) || open[key] == nil ? $0.record : record } ?? record
            let game = title(newest)
            let shares: Bool
            if let known = sharing[game] { shares = known } else { shares = await self.shares(game); sharing[game] = shares }
            if shares, closed[key] != nil {
                try await data.set(newest, for: key, in: shared)
                try await data.set(nil, for: key, in: unshared)
            } else if !shares, open[key] != nil {
                try await data.set(Unshared(newest), for: key, in: unshared)
                try await data.set(nil, for: key, in: shared)
            }
        }
    }

    private static func isNewer(_ date: Date?, than other: Date?) -> Bool {
        (date ?? .distantPast) > (other ?? .distantPast)
    }

    private func changed(_ titles: Set<TitleID>) {
        titles.forEach(hub.send)
    }

    private func friendChanged(_ friend: BurrowCore.PersonID) async {
        guard let data = person?.data.of(friend) else { return }
        let records = await Self.read { try await data.values(in: Self.shared) }, labels = await Self.read { try await data.values(in: Self.sharedLabels) }
        changed(Set(records.values.map(\.title)).union(labels.values.map(\.title)))
    }
}
