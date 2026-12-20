import Foundation
import GRDB
import PotooBurrow
import PotooInterface

enum SnapshotKind: String, Sendable {
    /// A save the game committed.
    case commit
    /// The copy a session's decision replaced, the cloud's or this device's.
    case replaced
    /// A save carried over from outside the app's history.
    case outside
}

enum SavesTables {
    static let snapshot = "saves_snapshot"
    static let lineage = "saves_lineage"
    static let current = "saves_current"
    static let policy = "saves_policy"
    static let outbox = RecordOutbox(module: "saves", kinds: [SavePolicy.self])

    static func migrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("saves.v1") { db in
            try db.create(table: snapshot) { table in
                table.autoIncrementedPrimaryKey("id")
                table.column("title", .text).notNull()
                table.column("slot", .integer).notNull()
                table.column("kind", .text).notNull()
                table.column("commitNumber", .integer).notNull()
                table.column("gameBuild", .text).notNull()
                table.column("digest", .text).notNull()
                table.column("taken", .datetime).notNull()
                table.column("entry", .text)
                table.column("folder", .text).notNull()
                table.uniqueKey(["title", "slot", "kind", "commitNumber", "digest"])
            }
            try db.create(table: lineage) { table in
                table.primaryKey("id", .text)
                table.column("title", .text).notNull()
                table.column("slot", .integer).notNull()
                table.column("entry", .blob).notNull()
                table.column("appended", .boolean).notNull()
                table.column("kept", .boolean).notNull().defaults(to: false)
            }
            try db.create(table: current) { table in
                table.column("title", .text).notNull()
                table.column("slot", .integer).notNull()
                table.column("entry", .text).notNull()
                table.primaryKey(["title", "slot"])
            }
            try db.create(table: policy) { table in
                table.primaryKey("title", .text)
                table.column("payload", .blob).notNull()
            }
            try outbox.create(in: db)
        }
        return migrator
    }

    static func policy(of title: TitleID, in db: Database) throws -> SavePolicy? {
        try Data.fetchOne(db, sql: "SELECT payload FROM \(policy) WHERE title = ?", arguments: [title.rawValue]).map { try Wire.decode(SavePolicy.self, from: $0) }
    }

    static func store(_ value: SavePolicy, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO \(policy) (title, payload) VALUES (?, ?)", arguments: [value.title.rawValue, try Wire.encode(value)])
    }

    static func entries(of title: TitleID, slot: UserSlot, in db: Database) throws -> [SaveLineageEntry] {
        try Data.fetchAll(db, sql: "SELECT entry FROM \(lineage) WHERE title = ? AND slot = ?", arguments: [title.rawValue, slot.rawValue])
            .map { try Wire.decode(SaveLineageEntry.self, from: $0) }
    }

    static func unappended(in db: Database) throws -> [SaveLineageEntry] {
        try Data.fetchAll(db, sql: "SELECT entry FROM \(lineage) WHERE appended = 0").map { try Wire.decode(SaveLineageEntry.self, from: $0) }
    }

    static func insert(_ entry: SaveLineageEntry, in db: Database) throws {
        try db.execute(
            sql: "INSERT OR IGNORE INTO \(lineage) (id, title, slot, entry, appended) VALUES (?, ?, ?, ?, 0)",
            arguments: [entry.id, entry.title.rawValue, entry.slot.rawValue, try Wire.encode(entry)]
        )
        try db.execute(
            sql: "INSERT OR REPLACE INTO \(current) (title, slot, entry) VALUES (?, ?, ?)",
            arguments: [entry.title.rawValue, entry.slot.rawValue, entry.id]
        )
    }

    static func setCurrent(_ entry: SaveLineageEntry, in db: Database) throws {
        try db.execute(
            sql: "INSERT OR REPLACE INTO \(current) (title, slot, entry) VALUES (?, ?, ?)",
            arguments: [entry.title.rawValue, entry.slot.rawValue, entry.id]
        )
    }

    static func clearCurrent(of title: TitleID, slot: UserSlot, in db: Database) throws {
        try db.execute(sql: "DELETE FROM \(current) WHERE title = ? AND slot = ?", arguments: [title.rawValue, slot.rawValue])
    }

    static func slots(in db: Database) throws -> [(TitleID, UserSlot)] {
        try Row.fetchAll(db, sql: "SELECT DISTINCT title, slot FROM \(lineage) ORDER BY title, slot").compactMap { row in
            UserSlot(rawValue: row["slot"]).map { (TitleID(row["title"] as String), $0) }
        }
    }

    static func currentEntry(of title: TitleID, slot: UserSlot, in db: Database) throws -> String? {
        try String.fetchOne(db, sql: "SELECT entry FROM \(current) WHERE title = ? AND slot = ?", arguments: [title.rawValue, slot.rawValue])
    }
}
