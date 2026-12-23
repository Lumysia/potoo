import struct BurrowCore.AppData
import struct BurrowCore.RecordSet
import Foundation
import GRDB
import PotooBurrow
import PotooInterface

/// The device's games and play choices, which every player shares, and the open player's
/// collections. The local tables are the truth on this device. Collections are the player's
/// personal records: every write also goes into the outbox in the same transaction, and once
/// Burrow is there the outbox is handed over and the player's other devices' changes are
/// mirrored back.
public actor Library: GameLibrary {
    private let device: any DatabaseWriter
    private let player: any DatabaseWriter
    private let hub = EventHub<LibraryChange>()
    private var burrow: AppData?
    private var listener: Task<Void, Never>?
    private var pumping = false
    private var refreshing = false
    private var refreshAgain = false
    private var pumpAgain = false

    static let outbox = RecordOutbox(module: "library", kinds: [CollectionMembership.self])

    /// `device` holds the games on the device, `player` the open player's collections.
    public init(device: any DatabaseWriter, player: any DatabaseWriter) throws(Reason) {
        self.device = device
        self.player = player
        do {
            try Self.deviceMigrator.migrate(device)
            try Self.playerMigrator.migrate(player)
        } catch {
            throw Reason(error)
        }
    }

    deinit {
        listener?.cancel()
    }

    /// Starts syncing the player's collections through Burrow: hands over what waited and
    /// follows the other devices. Burrow's change stream only says that something changed; the
    /// values are read afresh.
    public func connect(_ data: AppData) {
        burrow = data
        listener?.cancel()
        let memberships = data.changes(in: RecordSet<CollectionMembership>(CollectionMembership.self))
        listener = Task { [weak self] in for await _ in memberships { await self?.refresh() } }
        pump()
    }

    public func items() async -> [LibraryItem] {
        guard let (entries, choices) = try? await device.read({ db in (try Self.entries(db), try Self.choices(db)) }),
              let memberships = try? await player.read({ db in try Self.memberships(db) })
        else { return [] }
        return entries.map { entry in
            LibraryItem(
                entry: entry,
                collections: Set(memberships.filter { $0.title == entry.title }.map(\.collection)),
                choice: choices[entry.title]
            )
        }
    }

    public func item(_ title: TitleID) async -> LibraryItem? {
        await items().first { $0.entry.title == title }
    }

    public func add(_ game: HostGame, from host: PersonID) async throws(Reason) {
        let entry = LibraryEntry(title: game.title, name: game.name, host: host, added: Date())
        try await write(device) { db in try Self.store(entry, in: db) }
        changed(.items)
    }

    public func update(from games: [HostGame], on host: PersonID) async throws(Reason) {
        let names = Dictionary(games.map { ($0.title, $0.name) }, uniquingKeysWith: { first, _ in first })
        let renamed: Bool
        do {
            renamed = try await device.write { db in
                var renamed = false
                for var entry in try Self.entries(db) where entry.host == host {
                    guard let name = names[entry.title], name != entry.name else { continue }
                    entry.name = name
                    try Self.store(entry, in: db)
                    renamed = true
                }
                return renamed
            }
        } catch {
            throw Reason(error)
        }
        if renamed { changed(.items) }
    }

    public func remove(_ title: TitleID) async throws(Reason) {
        try await write(device) { db in
            guard try Self.entry(title, in: db) != nil else { throw Reason.notFound }
            try db.execute(sql: "DELETE FROM library_entries WHERE title = ?", arguments: [title.rawValue])
            try db.execute(sql: "DELETE FROM library_choices WHERE title = ?", arguments: [title.rawValue])
        }
        changed(.items)
    }

    public func setMember(_ title: TitleID, of collection: String, _ isMember: Bool) async throws(Reason) {
        guard await item(title) != nil else { throw Reason.notFound }
        let membership = CollectionMembership(collection: collection, title: title)
        try await write(player) { db in
            if isMember {
                try db.execute(sql: "INSERT OR IGNORE INTO library_memberships (collection, title) VALUES (?, ?)", arguments: [collection, title.rawValue])
                try Self.outbox.write(membership, in: db)
            } else {
                try db.execute(sql: "DELETE FROM library_memberships WHERE collection = ? AND title = ?", arguments: [collection, title.rawValue])
                try Self.outbox.remove(membership, in: db)
            }
        }
        changed(.items)
    }

    public func choice(for title: TitleID) async -> PlayChoice? {
        try? await device.read { db in try Self.choices(db)[title] }
    }

    public func choose(_ choice: PlayChoice) async throws(Reason) {
        try await write(device) { db in
            guard try Self.entry(choice.title, in: db) != nil else { throw Reason.notFound }
            try Self.store(choice, in: db)
        }
        changed(.choice(choice.title))
    }

    public nonisolated func changes() -> AsyncStream<LibraryChange> {
        hub.subscribe()
    }

    private func write(_ database: any DatabaseWriter, _ change: @escaping @Sendable (Database) throws -> Void) async throws(Reason) {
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
                try? await Self.outbox.pump(player, to: burrow)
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
        guard let fence = try? await player.read({ db in try Self.outbox.fence(in: db) }),
              let memberships = try? await burrow.elements(in: RecordSet<CollectionMembership>(CollectionMembership.self))
        else { return }
        let changed = (try? await player.write { db -> Bool in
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
        }) ?? false
        if changed { hub.send(.items) }
    }

    static var deviceMigrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("library.v1") { db in
            try db.create(table: "library_entries") { table in
                table.primaryKey("title", .text)
                table.column("payload", .blob).notNull()
            }
            try db.create(table: "library_choices") { table in
                table.primaryKey("title", .text)
                table.column("payload", .blob).notNull()
            }
        }
        migrator.registerMigration("library.localized-names") { db in
            for row in try Row.fetchAll(db, sql: "SELECT title, payload FROM library_entries") {
                let title: String = row["title"]
                let entry = try Self.localizingName(in: row["payload"])
                try db.execute(sql: "UPDATE library_entries SET payload = ? WHERE title = ?", arguments: [entry, title])
            }
        }
        return migrator
    }

    static func localizingName(in payload: Data) throws -> Data {
        guard var entry = try JSONSerialization.jsonObject(with: payload) as? [String: Any], let name = entry["name"] as? String else { return payload }
        entry["name"] = ["values": ["en": name]]
        return try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .withoutEscapingSlashes])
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

    static func entries(_ db: Database) throws -> [LibraryEntry] {
        try Data.fetchAll(db, sql: "SELECT payload FROM library_entries ORDER BY title").map { try Wire.decode(LibraryEntry.self, from: $0) }
    }

    static func choices(_ db: Database) throws -> [TitleID: PlayChoice] {
        let choices = try Data.fetchAll(db, sql: "SELECT payload FROM library_choices").map { try Wire.decode(PlayChoice.self, from: $0) }
        return Dictionary(choices.map { ($0.title, $0) }) { first, _ in first }
    }

    private static func memberships(_ db: Database) throws -> Set<CollectionMembership> {
        Set(try Row.fetchAll(db, sql: "SELECT collection, title FROM library_memberships").map { row in
            CollectionMembership(collection: row["collection"], title: TitleID(row["title"] as String))
        })
    }

    private static func entry(_ title: TitleID, in db: Database) throws -> LibraryEntry? {
        try Data.fetchOne(db, sql: "SELECT payload FROM library_entries WHERE title = ?", arguments: [title.rawValue]).map { try Wire.decode(LibraryEntry.self, from: $0) }
    }

    static func store(_ entry: LibraryEntry, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO library_entries (title, payload) VALUES (?, ?)", arguments: [entry.title.rawValue, try Wire.encode(entry)])
    }

    static func store(_ choice: PlayChoice, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO library_choices (title, payload) VALUES (?, ?)", arguments: [choice.title.rawValue, try Wire.encode(choice)])
    }
}
