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
    /// Which of each game's saves from before players had saves of their own were brought over,
    /// and by whose part of the app.
    static let separated = "saves_separated"
    static let policy = "saves_policy"
    static let outbox = RecordOutbox(module: "saves", kinds: [SavePolicy.self])

    /// The device's store: every save on it with its history and backups, whoever plays. A device
    /// that had the app before it had players has a store of the same name from then, which
    /// nothing reads; its tables make room and keep what they hold.
    static func deviceMigrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("saves.device.v1") { db in
            try setAsideHistoryFromBeforePlayers(in: db)
            try createHistory(in: db)
            try db.create(table: separated) { table in
                table.column("title", .text).notNull()
                table.column("player", .text).notNull()
                table.column("place", .text).notNull()
                table.primaryKey(["title", "player", "place"])
            }
        }
        return migrator
    }

    /// The player's store: their policy for each game. Its history tables are from before the
    /// device kept them.
    static func playerMigrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("saves.v1") { db in
            try createHistory(in: db)
            try db.create(table: policy) { table in
                table.primaryKey("title", .text)
                table.column("payload", .blob).notNull()
            }
            try outbox.create(in: db)
        }
        return migrator
    }

    private static func setAsideHistoryFromBeforePlayers(in db: Database) throws {
        for table in [snapshot, lineage, current] where try db.tableExists(table) {
            try db.rename(table: table, to: "\(table)_before_players")
        }
    }

    private static func createHistory(in db: Database) throws {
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
    }

    static func policy(of title: TitleID, in db: Database) throws -> SavePolicy? {
        try Data.fetchOne(db, sql: "SELECT payload FROM \(policy) WHERE title = ?", arguments: [title.rawValue]).map { try Wire.decode(SavePolicy.self, from: $0) }
    }

    static func store(_ value: SavePolicy, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO \(policy) (title, payload) VALUES (?, ?)", arguments: [value.title.rawValue, try Wire.encode(value)])
    }

    static func entries(of title: TitleID, part: SavePart, in db: Database) throws -> [SaveLineageEntry] {
        try Data.fetchAll(db, sql: "SELECT entry FROM \(lineage) WHERE title = ? AND slot = ?", arguments: [title.rawValue, part.rawValue])
            .map { try Wire.decode(SaveLineageEntry.self, from: $0) }
    }

    static func entries(of title: TitleID, in db: Database) throws -> [SaveLineageEntry] {
        try Data.fetchAll(db, sql: "SELECT entry FROM \(lineage) WHERE title = ?", arguments: [title.rawValue]).map { try Wire.decode(SaveLineageEntry.self, from: $0) }
    }

    static func unappended(in db: Database) throws -> [SaveLineageEntry] {
        try Data.fetchAll(db, sql: "SELECT entry FROM \(lineage) WHERE appended = 0").map { try Wire.decode(SaveLineageEntry.self, from: $0) }
    }

    static func insert(_ entry: SaveLineageEntry, in db: Database) throws {
        try record(entry, kept: false, in: db)
        try setCurrent(entry, in: db)
    }

    /// Adds an entry to the history without making it the save's current version.
    static func record(_ entry: SaveLineageEntry, kept: Bool, in db: Database) throws {
        try db.execute(
            sql: "INSERT OR IGNORE INTO \(lineage) (id, title, slot, entry, appended, kept) VALUES (?, ?, ?, ?, 0, ?)",
            arguments: [entry.id, entry.title.rawValue, entry.part.rawValue, try Wire.encode(entry), kept]
        )
    }

    static func setCurrent(_ entry: SaveLineageEntry, in db: Database) throws {
        try setCurrent(entry.id, of: entry.title, part: entry.part, in: db)
    }

    static func setCurrent(_ entry: String, of title: TitleID, part: SavePart, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO \(current) (title, slot, entry) VALUES (?, ?, ?)", arguments: [title.rawValue, part.rawValue, entry])
    }

    static func holds(_ entry: String, in db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT 1 FROM \(lineage) WHERE id = ?", arguments: [entry]) ?? false
    }

    static func clearCurrent(of title: TitleID, part: SavePart, in db: Database) throws {
        try db.execute(sql: "DELETE FROM \(current) WHERE title = ? AND slot = ?", arguments: [title.rawValue, part.rawValue])
    }

    static func parts(in db: Database) throws -> [(TitleID, SavePart)] {
        try Row.fetchAll(db, sql: "SELECT DISTINCT title, slot FROM \(lineage) ORDER BY title, slot").compactMap { row in
            SavePart(rawValue: row["slot"]).map { (TitleID(row["title"] as String), $0) }
        }
    }

    static func currentEntry(of title: TitleID, part: SavePart, in db: Database) throws -> String? {
        try String.fetchOne(db, sql: "SELECT entry FROM \(current) WHERE title = ? AND slot = ?", arguments: [title.rawValue, part.rawValue])
    }

    static func isSeparated(_ title: TitleID, _ player: PlayerID, _ place: JointPlace, in db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT 1 FROM \(separated) WHERE title = ? AND player = ? AND place = ?", arguments: [title.rawValue, player.rawValue, place.rawValue]) ?? false
    }

    static func setSeparated(_ title: TitleID, _ player: PlayerID, _ place: JointPlace, in db: Database) throws {
        try db.execute(sql: "INSERT OR IGNORE INTO \(separated) (title, player, place) VALUES (?, ?, ?)", arguments: [title.rawValue, player.rawValue, place.rawValue])
    }

    /// Forgets everything kept of a slot's saves and returns the backup folders to delete.
    static func erase(_ slot: UserSlot, in db: Database) throws -> [String] {
        let folders = try String.fetchAll(db, sql: "SELECT folder FROM \(snapshot) WHERE slot = ?", arguments: [slot.rawValue])
        for table in [snapshot, lineage, current] {
            try db.execute(sql: "DELETE FROM \(table) WHERE slot = ?", arguments: [slot.rawValue])
        }
        return folders
    }
}
