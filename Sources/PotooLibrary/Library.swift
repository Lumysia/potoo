import BurrowCore
import Foundation
import GRDB
import PotooBurrow
import PotooInterface

public actor Library: GameLibrary {
    private let games: HomeMenu
    private let player: any DatabaseWriter
    private let records: RecordSync
    private var listener: Task<Void, Never>?

    static let outbox = RecordOutbox(module: "library", kinds: [CollectionMembership.self])

    public init(games: HomeMenu, player: any DatabaseWriter) throws(Reason) {
        self.games = games
        self.player = player
        records = RecordSync(Self.outbox, in: player)
        do {
            try Self.playerMigrator.migrate(player)
        } catch {
            throw Reason(error)
        }
    }

    deinit {
        listener?.cancel()
    }

    public func connect(_ data: AppData) {
        records.connect(data)
        listener?.cancel()
        let memberships = data.changes(in: RecordSet<CollectionMembership>(CollectionMembership.self))
        listener = Task { [weak self] in for await _ in memberships { await self?.refresh() } }
        Task { await records.send() }
    }

    public func disconnect() {
        listener?.cancel()
        listener = nil
        records.disconnect()
    }

    public func items() async throws(Reason) -> [LibraryItem] {
        let (entries, choices) = try await games.games()
        let memberships: Set<CollectionMembership>
        do {
            memberships = try await player.read { db in try Self.memberships(db) }
        } catch {
            throw Reason(error)
        }
        return entries.map { entry in
            LibraryItem(
                entry: entry,
                collections: Set(memberships.filter { $0.title == entry.title }.map(\.collection)),
                choice: choices[entry.title]
            )
        }
    }

    public func add(_ game: HostGame, from host: PersonRef) async throws(Reason) {
        try await games.add(game, from: host)
    }

    public func update(from offered: [HostGame], on host: PersonRef) async throws(Reason) {
        try await games.update(from: offered, on: host)
    }

    public func remove(_ title: TitleID) async throws(Reason) {
        try await games.remove(title)
    }

    public func choice(for title: TitleID) async -> PlayChoice? {
        await games.choice(for: title)
    }

    public func choose(_ choice: PlayChoice) async throws(Reason) {
        try await games.choose(choice)
    }

    public func item(_ title: TitleID) async -> LibraryItem? {
        await HomeMenu.log.attempt("read-item") { try await items() }?.first { $0.entry.title == title }
    }

    public func setMember(_ title: TitleID, of collection: String, _ isMember: Bool) async throws(Reason) {
        guard try await games.has(title) else { throw Reason.notFound }
        let membership = CollectionMembership(collection: collection, title: title)
        do {
            try await player.write { db in
                if isMember {
                    try db.execute(sql: "INSERT OR IGNORE INTO library_memberships (collection, title) VALUES (?, ?)", arguments: [collection, title.rawValue])
                    try Self.outbox.write(membership, in: db)
                } else {
                    try db.execute(sql: "DELETE FROM library_memberships WHERE collection = ? AND title = ?", arguments: [collection, title.rawValue])
                    try Self.outbox.remove(membership, in: db)
                }
            }
        } catch {
            throw Reason(error)
        }
        games.hub.send(.items)
        Task { await records.send() }
    }

    public nonisolated func changes() -> AsyncStream<LibraryChange> {
        games.changes()
    }

    private func refresh() async {
        await records.receive { data in
            try await data.elements(in: RecordSet<CollectionMembership>(CollectionMembership.self))
        } adopt: { memberships, fence in
            let changed = try await player.write { db in
                var changed = false
                let local = try Self.memberships(db)
                for membership in memberships.symmetricDifference(local) {
                    guard try Self.outbox.mayAdopt(CollectionMembership.self, key: membership.recordKey, since: fence, in: db) else { continue }
                    if memberships.contains(membership) {
                        try db.execute(sql: "INSERT OR IGNORE INTO library_memberships (collection, title) VALUES (?, ?)", arguments: [membership.collection, membership.title.rawValue])
                    } else {
                        try db.execute(sql: "DELETE FROM library_memberships WHERE collection = ? AND title = ?", arguments: [membership.collection, membership.title.rawValue])
                    }
                    changed = true
                }
                return changed
            }
            if changed { games.hub.send(.items) }
        }
    }

    static var playerMigrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("library.v1") { db in
            try db.create(table: "library_memberships") { table in
                table.column("collection", .text).notNull()
                table.column("title", .text).notNull()
                table.primaryKey(["collection", "title"])
            }
            try Self.outbox.create(in: db)
        }
        return migrator
    }

    private static func memberships(_ db: Database) throws -> Set<CollectionMembership> {
        Set(try Row.fetchAll(db, sql: "SELECT collection, title FROM library_memberships").map { row in
            CollectionMembership(collection: row["collection"], title: TitleID(row["title"] as String))
        })
    }
}
