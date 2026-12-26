import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface

public actor RecordsModule: GameRecords {
    public typealias Accounts = @Sendable (TitleID, PersonRef) async -> String?

    static let shared = LatestRecords<String, GameRecord>(GameRecord.self)
    static let unshared = LatestRecords<String, Unshared<GameRecord>>(Unshared<GameRecord>.self)
    static let labels = LatestRecords<String, BoardLabel>(BoardLabel.self)
    static let log = Log("records")
    private static let togetherWithin: TimeInterval = 5
    private static let boardsTogether = 3

    private struct Person {
        var data: AppData
        var directory: FriendDirectory
        var me: PersonID
    }

    private let server: any RoomServer
    private let settings: any SettingsStore
    private let accounts: Accounts
    private var person: Person?
    private var following: [Task<Void, Never>] = []
    private let writing = Turns<Everything>()
    private let hub = EventHub<TitleID>()

    public init(server: any RoomServer, settings: any SettingsStore, accounts: @escaping Accounts) {
        self.server = server
        self.settings = settings
        self.accounts = accounts
    }

    public func connect(_ data: AppData, directory: FriendDirectory, as me: PersonID) {
        following.forEach { $0.cancel() }
        person = Person(data: data, directory: directory, me: me)
        let set = settings.changes()
        let mine = data.changes(in: Self.shared), kept = data.changes(in: Self.unshared)
        let named = data.changes(in: Self.labels), friends = data.others(changing: Self.shared)
        following = [
            Task { [weak self] in
                await self?.placeAll()
                for await setting in set where setting == GameRecordSettings.shareScores { await self?.placeAll() }
            },
            Task { [weak self] in for await records in mine { await self?.changed(Set(records.values.map(\.title))) } },
            Task { [weak self] in for await records in kept { await self?.changed(Set(records.values.map(\.record.title))) } },
            Task { [weak self] in for await labels in named { await self?.changed(Set(labels.values.map(\.title))) } },
            Task { [weak self] in for await friend in friends { await self?.friendChanged(friend) } },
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
        let me = PersonRef(person.me)
        var scores: [String: [(RecordedScore, BoardScore)]] = [:]
        if let account = await accounts(title, me) {
            add(await own(of: title).filter { $0.account == account }, of: me, to: &scores)
        }
        for (friend, records) in await friendsRecords(of: title) { add(records, of: friend, to: &scores) }
        let labels = await labels(of: title)
        return Set(scores.keys).union(labels.keys).map { id in
            let found = scores[id] ?? []
            let label = labels[id]
            var board = ScoreBoard(id: id, gameName: found.first?.0.name ?? label?.gameName ?? id, gameOrder: found.lazy.compactMap(\.0.order).first, label: label, scores: [])
            let isBetter: (BoardScore, BoardScore) -> Bool = board.order == .highestFirst ? { $0.value > $1.value } : { $0.value < $1.value }
            var best: [PersonRef: BoardScore] = [:]
            for (_, score) in found where best[score.person].map({ isBetter(score, $0) }) ?? true { best[score.person] = score }
            board.scores = best.values.sorted { $0.value == $1.value ? $0.person.rawValue < $1.person.rawValue : isBetter($0, $1) }
            return board
        }.sorted { $0.gameName.compare($1.gameName, options: .numeric) == .orderedAscending }
    }

    private func add(_ records: [GameRecord], of person: PersonRef, to scores: inout [String: [(RecordedScore, BoardScore)]]) {
        let read = records.compactMap { record in
            server.score(in: record.kept).map { score in
                let before = record.first.flatMap { server.score(in: KeptRecord(account: record.account, key: record.key, value: $0)) }
                let begun = before.map { $0.made ?? record.begun } ?? score.made ?? record.made
                return (score, begun: begun, isFirst: before.map { $0.value == score.value } ?? true)
            }
        }
        for (score, begun, isFirst) in read {
            let together = read.filter { other in
                guard let begun, let its = other.begun else { return false }
                return abs(its.timeIntervalSince(begun)) <= Self.togetherWithin
            }
            let isFromSave = isFirst && Set(together.map(\.0.board)).count >= Self.boardsTogether
            scores[score.board, default: []].append((score, BoardScore(person: person, value: score.value, made: score.made, isFromSave: isFromSave)))
        }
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

    public func label(_ board: ScoreBoard.ID, of title: TitleID, name: String?, order: ScoreOrder?, unit: ScoreUnit?) async throws(Reason) {
        let data = try connected().data
        let known = await boards(of: title).first { $0.id == board }
        try await writing.take(.everything) { () async throws(Reason) in
            let isLabelled = name != nil || order != nil || unit != nil
            let label = isLabelled ? BoardLabel(title: title, board: board, gameName: known?.gameName, name: name, order: order, unit: unit) : nil
            do {
                try await data.set(label, for: BoardLabel.recordKey(title: title, board: board), in: Self.labels)
            } catch {
                throw Reason(error)
            }
            hub.send(title)
        }
    }

    func known(of title: TitleID) async -> [KeptRecord] {
        await own(of: title).map(\.kept) + friendsRecords(of: title).flatMap { $0.1.map(\.kept) }
    }

    func own(of title: TitleID, account: String) async -> [KeptRecord] {
        await own(of: title).filter { $0.account == account }.map(\.kept)
    }

    func isAccount(_ account: String, of person: PersonID, in title: TitleID) async -> Bool {
        await accounts(title, PersonRef(person)) == account
    }

    func store(_ record: KeptRecord, of title: TitleID, session: SessionID?) async {
        guard let data = person?.data else { return }
        await writing.take(.everything) {
            let shares = await shares(title)
            let key = GameRecord.recordKey(title: title, account: record.account, key: record.key)
            let before = await own(of: title).first { $0.recordKey == key }
            let stored = record.value.map { GameRecord(title: title, account: record.account, key: record.key, value: $0, made: Date(), session: session, first: before.map { $0.first ?? $0.value }, begun: before.map { $0.begun ?? $0.made } ?? nil) }
            do {
                try await data.set(shares ? stored : nil, for: key, in: Self.shared)
                try await data.set(shares ? nil : stored.map(Unshared.init), for: key, in: Self.unshared)
            } catch {
                Self.log.problem("phase=store bytes=\(record.value?.count ?? 0) reason=\(Reason(error).code)")
            }
        }
    }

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

    private func own(of title: TitleID) async -> [GameRecord] {
        guard let data = person?.data else { return [] }
        let shared = await Self.read { try await data.values(in: Self.shared) }.values.filter { $0.title == title }
        let unshared = await Self.read { try await data.values(in: Self.unshared) }.values.map(\.record).filter { $0.title == title }
        return Dictionary((shared + unshared).map { ($0.recordKey, $0) }) { Self.isNewer($1.made, than: $0.made) ? $1 : $0 }.values.sorted { $0.recordKey < $1.recordKey }
    }

    private func friendsRecords(of title: TitleID) async -> [(PersonRef, [GameRecord])] {
        guard let person else { return [] }
        var found: [(PersonRef, [GameRecord])] = []
        for friend in await friends(of: person) {
            let id = PersonRef(friend)
            let records = await Self.read { try await person.data.of(friend).values(in: Self.shared) }.values.filter { $0.title == title }
            guard !records.isEmpty, let account = await accounts(title, id) else { continue }
            let own = records.filter { $0.account == account }
            if own.count < records.count { Self.log.problem("phase=read left-out=\(records.count - own.count) reason=another-account") }
            if !own.isEmpty { found.append((id, own.sorted { $0.recordKey < $1.recordKey })) }
        }
        return found
    }

    private func labels(of title: TitleID) async -> [String: BoardLabel] {
        guard let data = person?.data else { return [:] }
        let own = await Self.read { try await data.values(in: Self.labels) }.values.filter { $0.title == title }
        return Dictionary(own.map { ($0.board, $0) }) { $0.made > $1.made ? $0 : $1 }
    }

    private static func read<Value>(_ values: () async throws -> [String: Value]) async -> [String: Value] {
        await log.attempt("read", values) ?? [:]
    }

    func accounts(of people: Set<PersonID>, in title: TitleID) async -> Set<String> {
        var found: Set<String> = []
        for person in people {
            if let account = await accounts(title, PersonRef(person)) { found.insert(account) }
        }
        return found
    }

    private func friends(of person: Person) async -> [PersonID] {
        await MainActor.run { person.directory.friends.map(\.id) }
    }

    /// A record is written where it goes before it leaves where it was, so a stop in between loses
    /// nothing.
    private func placeAll() async {
        guard let data = person?.data else { return }
        await writing.take(.everything) {
            do {
                try await place(in: data)
            } catch {
                Self.log.problem("phase=place reason=\(Reason(error).code)")
            }
        }
    }

    private func place(in data: AppData) async throws(BurrowError) {
        let open = try await data.values(in: Self.shared), closed = try await data.values(in: Self.unshared)
        var sharing: [TitleID: Bool] = [:]
        for key in Set(open.keys).union(closed.keys) {
            guard let record = open[key] ?? closed[key]?.record else { continue }
            let newest = closed[key].map { Self.isNewer($0.record.made, than: open[key]?.made) || open[key] == nil ? $0.record : record } ?? record
            let game = newest.title
            let shares: Bool
            if let known = sharing[game] { shares = known } else { shares = await self.shares(game); sharing[game] = shares }
            if shares, closed[key] != nil {
                try await data.set(newest, for: key, in: Self.shared)
                try await data.set(nil, for: key, in: Self.unshared)
            } else if !shares, open[key] != nil {
                try await data.set(Unshared(newest), for: key, in: Self.unshared)
                try await data.set(nil, for: key, in: Self.shared)
            }
        }
    }

    private static func isNewer(_ date: Date?, than other: Date?) -> Bool {
        (date ?? .distantPast) > (other ?? .distantPast)
    }

    private func changed(_ titles: Set<TitleID>) {
        titles.forEach(hub.send)
    }

    private func friendChanged(_ friend: PersonID) async {
        guard let data = person?.data.of(friend) else { return }
        changed(Set(await Self.read { try await data.values(in: Self.shared) }.values.map(\.title)))
    }
}
