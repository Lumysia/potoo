import struct BurrowCore.AppData
import struct BurrowCore.LatestRecords
import struct BurrowCore.RecordSet
import Foundation
import GRDB
import PotooBurrow
import PotooInterface

/// The person's games, collections and play choices. The local tables are the truth on this
/// device; every write also goes into the outbox in the same transaction, and once Burrow is
/// there the outbox is handed over and the person's other devices' writes are mirrored back.
public actor Library: GameLibrary {
    private let database: any DatabaseWriter
    private let outbox = RecordOutbox(module: "library", kinds: [LibraryEntry.self, CollectionMembership.self, PlayChoice.self])
    private let hub = EventHub<LibraryChange>()
    private var burrow: AppData?
    private var listeners: [Task<Void, Never>] = []
    private var pumping = false
    private var refreshing = false
    private var refreshAgain = false
    private var pumpAgain = false

    public init(database: any DatabaseWriter) throws(Reason) {
        self.database = database
        do {
            try Self.migrator(outbox).migrate(database)
        } catch {
            throw Reason(error)
        }
    }

    deinit {
        for listener in listeners { listener.cancel() }
    }

    /// Starts syncing through Burrow: hands over what waited and follows the other devices.
    /// Burrow's change streams only say that something changed; the values are read afresh.
    public func connect(_ data: AppData) {
        burrow = data
        listeners.forEach { $0.cancel() }
        let entries = data.changes(in: LatestRecords<String, LibraryEntry>(LibraryEntry.self))
        let memberships = data.changes(in: RecordSet<CollectionMembership>(CollectionMembership.self))
        let choices = data.changes(in: LatestRecords<String, PlayChoice>(PlayChoice.self))
        listeners = [
            Task { [weak self] in for await _ in entries { await self?.refresh() } },
            Task { [weak self] in for await _ in memberships { await self?.refresh() } },
            Task { [weak self] in for await _ in choices { await self?.refresh() } },
        ]
        pump()
    }

    public func items() async -> [LibraryItem] {
        (try? await database.read { db in try Self.items(db) }) ?? []
    }

    public func item(_ title: TitleID) async -> LibraryItem? {
        await items().first { $0.entry.title == title }
    }

    public func add(_ game: HostGame, from host: PersonID) async throws(Reason) {
        let entry = LibraryEntry(title: game.title, name: game.name, host: host, added: Date(), cover: game.cover)
        try await write { db in
            try Self.store(entry, in: db)
            try self.outbox.write(entry, in: db)
        }
        changed(.items)
    }

    public func remove(_ title: TitleID) async throws(Reason) {
        try await write { db in
            guard var entry = try Self.entry(title, in: db), !entry.removed else { throw Reason.notFound }
            entry.removed = true
            try Self.store(entry, in: db)
            try self.outbox.write(entry, in: db)
        }
        changed(.items)
    }

    public func setMember(_ title: TitleID, of collection: String, _ isMember: Bool) async throws(Reason) {
        let membership = CollectionMembership(collection: collection, title: title)
        try await write { db in
            guard try Self.entry(title, in: db)?.removed == false else { throw Reason.notFound }
            if isMember {
                try db.execute(sql: "INSERT OR IGNORE INTO library_memberships (collection, title) VALUES (?, ?)", arguments: [collection, title.rawValue])
                try self.outbox.write(membership, in: db)
            } else {
                try db.execute(sql: "DELETE FROM library_memberships WHERE collection = ? AND title = ?", arguments: [collection, title.rawValue])
                try self.outbox.remove(membership, in: db)
            }
        }
        changed(.items)
    }

    public func choice(for title: TitleID) async -> PlayChoice? {
        try? await database.read { db in try Self.choice(title, in: db) }
    }

    public func choose(_ choice: PlayChoice) async throws(Reason) {
        try await write { db in
            guard try Self.entry(choice.title, in: db)?.removed == false else { throw Reason.notFound }
            try Self.store(choice, in: db)
            try self.outbox.write(choice, in: db)
        }
        changed(.choice(choice.title))
    }

    public nonisolated func changes() -> AsyncStream<LibraryChange> {
        hub.subscribe()
    }

    private func write(_ change: @escaping @Sendable (Database) throws -> Void) async throws(Reason) {
        do {
            try await database.write(change)
        } catch let reason as Reason {
            throw reason
        } catch {
            throw Reason(error)
        }
    }

    private func changed(_ change: LibraryChange) {
        hub.send(change)
        pump()
    }

    private func pump() {
        guard let burrow else { return }
        guard !pumping else {
            pumpAgain = true
            return
        }
        pumping = true
        Task {
            repeat {
                pumpAgain = false
                try? await outbox.pump(database, to: burrow)
            } while pumpAgain
            pumping = false
        }
    }

    private func refresh() async {
        guard !refreshing else {
            refreshAgain = true
            return
        }
        refreshing = true
        repeat {
            refreshAgain = false
            await absorbBurrow()
        } while refreshAgain
        refreshing = false
    }

    private func absorbBurrow() async {
        guard let burrow else { return }
        guard let fence = try? await database.read({ [outbox] db in try outbox.fence(in: db) }),
              let entries = try? await burrow.values(in: LatestRecords<String, LibraryEntry>(LibraryEntry.self)),
              let memberships = try? await burrow.elements(in: RecordSet<CollectionMembership>(CollectionMembership.self)),
              let choices = try? await burrow.values(in: LatestRecords<String, PlayChoice>(PlayChoice.self))
        else { return }
        let changes = (try? await database.write { [outbox] db -> [LibraryChange] in
            var changes: [LibraryChange] = []
            for (key, entry) in entries where key == entry.recordKey {
                guard try outbox.mayAdopt(LibraryEntry.self, key: key, since: fence, in: db), try Self.entry(entry.title, in: db) != entry else { continue }
                try Self.store(entry, in: db)
                changes.append(.items)
            }
            let local = try Self.memberships(db)
            for membership in memberships.symmetricDifference(local) {
                guard try outbox.mayAdopt(CollectionMembership.self, key: membership.recordKey, since: fence, in: db) else { continue }
                if memberships.contains(membership) {
                    try db.execute(sql: "INSERT OR IGNORE INTO library_memberships (collection, title) VALUES (?, ?)", arguments: [membership.collection, membership.title.rawValue])
                } else {
                    try db.execute(sql: "DELETE FROM library_memberships WHERE collection = ? AND title = ?", arguments: [membership.collection, membership.title.rawValue])
                }
                changes.append(.items)
            }
            for (key, choice) in choices where key == choice.recordKey {
                guard try outbox.mayAdopt(PlayChoice.self, key: key, since: fence, in: db), try Self.choice(choice.title, in: db) != choice else { continue }
                try Self.store(choice, in: db)
                changes.append(.choice(choice.title))
            }
            return changes
        }) ?? []
        for change in Set(changes) { hub.send(change) }
    }

    private static func migrator(_ outbox: RecordOutbox) -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("library.v1") { db in
            try db.create(table: "library_entries") { table in
                table.primaryKey("title", .text)
                table.column("payload", .blob).notNull()
            }
            try db.create(table: "library_memberships") { table in
                table.column("collection", .text).notNull()
                table.column("title", .text).notNull()
                table.primaryKey(["collection", "title"])
            }
            try db.create(table: "library_choices") { table in
                table.primaryKey("title", .text)
                table.column("payload", .blob).notNull()
            }
            try outbox.create(in: db)
        }
        return migrator
    }

    private static func items(_ db: Database) throws -> [LibraryItem] {
        let memberships = try memberships(db)
        let choices = try Data.fetchAll(db, sql: "SELECT payload FROM library_choices").map { try Wire.decode(PlayChoice.self, from: $0) }
        return try Data.fetchAll(db, sql: "SELECT payload FROM library_entries ORDER BY title")
            .map { try Wire.decode(LibraryEntry.self, from: $0) }
            .filter { !$0.removed }
            .map { entry in
                LibraryItem(
                    entry: entry,
                    collections: Set(memberships.filter { $0.title == entry.title }.map(\.collection)),
                    choice: choices.first { $0.title == entry.title }
                )
            }
    }

    private static func memberships(_ db: Database) throws -> Set<CollectionMembership> {
        Set(try Row.fetchAll(db, sql: "SELECT collection, title FROM library_memberships").map { row in
            CollectionMembership(collection: row["collection"], title: TitleID(row["title"] as String))
        })
    }

    private static func entry(_ title: TitleID, in db: Database) throws -> LibraryEntry? {
        try Data.fetchOne(db, sql: "SELECT payload FROM library_entries WHERE title = ?", arguments: [title.rawValue]).map { try Wire.decode(LibraryEntry.self, from: $0) }
    }

    private static func choice(_ title: TitleID, in db: Database) throws -> PlayChoice? {
        try Data.fetchOne(db, sql: "SELECT payload FROM library_choices WHERE title = ?", arguments: [title.rawValue]).map { try Wire.decode(PlayChoice.self, from: $0) }
    }

    private static func store(_ entry: LibraryEntry, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO library_entries (title, payload) VALUES (?, ?)", arguments: [entry.title.rawValue, try Wire.encode(entry)])
    }

    private static func store(_ choice: PlayChoice, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO library_choices (title, payload) VALUES (?, ?)", arguments: [choice.title.rawValue, try Wire.encode(choice)])
    }
}
