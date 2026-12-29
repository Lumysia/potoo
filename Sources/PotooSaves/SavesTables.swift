import Foundation
import GRDB
import PotooBurrow
import PotooInterface

enum SnapshotKind: String, Sendable {
    case commit
    case replaced
    case outside
}

enum SavesTables {
    static let snapshot = "saves_snapshot"
    static let lineage = "saves_lineage"
    static let current = "saves_current"
    static let leftOpen = "saves_left_open"
    static let separated = "saves_separated"
    static let first = "saves_first_holder"
    static let played = "saves_played"
    static let playedOffline = "saves_played_offline"
    static let policy = "saves_policy"
    static let place = "saves_place"
    static let inICloud = "saves_in_icloud"
    static let outbox = RecordOutbox(module: "saves", kinds: [SavePolicy.self])

    /// A device that had the app before it had players has a store of the same name, which nothing
    /// reads; its tables make room and keep what they hold.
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
        migrator.registerMigration("saves.device.v2") { db in
            try nameHolders(in: db)
            try db.create(table: first) { table in table.column("holder", .text).notNull() }
            try db.create(table: played) { table in
                table.primaryKey("title", .text)
                table.column("holder", .text).notNull()
            }
            try db.create(table: playedOffline) { table in
                table.column("title", .text).notNull()
                table.column("slot", .integer).notNull()
                table.primaryKey(["title", "slot"])
            }
        }
        migrator.registerMigration("saves.device.v3") { db in
            try db.create(table: leftOpen) { table in
                table.column("holder", .text).notNull()
                table.column("title", .text).notNull()
                table.column("slot", .integer).notNull()
                table.column("entry", .text).notNull()
                table.primaryKey(["holder", "title", "slot", "entry"])
            }
        }
        migrator.registerMigration("saves.device.v4") { db in
            try db.alter(table: lineage) { table in table.add(column: "person", .text) }
        }
        migrator.registerMigration("saves.device.v5") { db in
            try db.create(table: inICloud) { table in table.primaryKey("person", .text) }
            try db.execute(sql: "INSERT INTO \(inICloud) (person) SELECT DISTINCT person FROM \(lineage) WHERE appended = 1 AND person IS NOT NULL")
        }
        return migrator
    }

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
        migrator.registerMigration("saves.v2") { db in
            try db.create(table: place) { table in
                table.primaryKey("id", .integer)
                table.column("payload", .blob).notNull()
            }
        }
        return migrator
    }

    private static func setAsideHistoryFromBeforePlayers(in db: Database) throws {
        for table in [snapshot, lineage, current] where try db.tableExists(table) {
            try db.rename(table: table, to: "\(table)_before_players")
        }
    }

    private static func nameHolders(in db: Database) throws {
        for table in [snapshot, lineage, current] { try db.rename(table: table, to: "\(table)_before_holders") }
        try createHistory(in: db, naming: true)
        for (table, columns) in [
            (snapshot, "id, title, slot, kind, commitNumber, gameBuild, digest, taken, entry, folder"),
            (lineage, "id, title, slot, entry, appended, kept"),
            (current, "title, slot, entry"),
        ] {
            try db.execute(
                sql: "INSERT INTO \(table) (holder, \(columns)) SELECT CASE slot WHEN ? THEN ? ELSE ? END, \(columns) FROM \(table)_before_holders",
                arguments: [SavePart.device.rawValue, SaveRows.undecided, SaveRows.shared]
            )
            try db.drop(table: "\(table)_before_holders")
        }
    }

    private static func createHistory(in db: Database, naming holder: Bool = false) throws {
        let holders = holder ? ["holder"] : []
        try db.create(table: snapshot) { table in
            table.autoIncrementedPrimaryKey("id")
            if holder { table.column("holder", .text).notNull() }
            table.column("title", .text).notNull()
            table.column("slot", .integer).notNull()
            table.column("kind", .text).notNull()
            table.column("commitNumber", .integer).notNull()
            table.column("gameBuild", .text).notNull()
            table.column("digest", .text).notNull()
            table.column("taken", .datetime).notNull()
            table.column("entry", .text)
            table.column("folder", .text).notNull()
            table.uniqueKey(holders + ["title", "slot", "kind", "commitNumber", "digest"])
        }
        try db.create(table: lineage) { table in
            table.column("id", .text).notNull()
            if holder { table.column("holder", .text).notNull() }
            table.column("title", .text).notNull()
            table.column("slot", .integer).notNull()
            table.column("entry", .blob).notNull()
            table.column("appended", .boolean).notNull()
            table.column("kept", .boolean).notNull().defaults(to: false)
            table.primaryKey(["id"] + holders)
        }
        try db.create(table: current) { table in
            if holder { table.column("holder", .text).notNull() }
            table.column("title", .text).notNull()
            table.column("slot", .integer).notNull()
            table.column("entry", .text).notNull()
            table.primaryKey(holders + ["title", "slot"])
        }
    }

    static func policy(of title: TitleID, in db: Database) throws -> SavePolicy? {
        try Data.fetchOne(db, sql: "SELECT payload FROM \(policy) WHERE title = ?", arguments: [title.rawValue]).map { try Wire.decode(SavePolicy.self, from: $0) }
    }

    static func store(_ value: SavePolicy, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO \(policy) (title, payload) VALUES (?, ?)", arguments: [value.title.rawValue, try Wire.encode(value)])
    }

    static func place(in db: Database) throws -> ChosenPlace? {
        try Data.fetchOne(db, sql: "SELECT payload FROM \(place)").map { try Wire.decode(ChosenPlace.self, from: $0) }
    }

    static func setPlace(_ value: ChosenPlace, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO \(place) (id, payload) VALUES (1, ?)", arguments: [try Wire.encode(value)])
    }

    /// People whose saves went to iCloud from this device.
    static func isInICloud(_ person: PersonRef, in db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT 1 FROM \(inICloud) WHERE person = ?", arguments: [person.rawValue]) ?? false
    }

    static func setInICloud(_ person: PersonRef, in db: Database) throws {
        try db.execute(sql: "INSERT OR IGNORE INTO \(inICloud) (person) VALUES (?)", arguments: [person.rawValue])
    }

    static func isSeparated(_ title: TitleID, _ player: PlayerID, _ place: JointPlace, in db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT 1 FROM \(separated) WHERE title = ? AND player = ? AND place = ?", arguments: [title.rawValue, player.rawValue, place.rawValue]) ?? false
    }

    static func setSeparated(_ title: TitleID, _ player: PlayerID, _ place: JointPlace, in db: Database) throws {
        try db.execute(sql: "INSERT OR IGNORE INTO \(separated) (title, player, place) VALUES (?, ?, ?)", arguments: [title.rawValue, player.rawValue, place.rawValue])
    }

    static func isSeparated(_ title: TitleID, in db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT 1 FROM \(separated) WHERE title = ? AND place = ?", arguments: [title.rawValue, JointPlace.here.rawValue]) ?? false
    }

    static func titles(in db: Database) throws -> Set<TitleID> {
        Set(try String.fetchAll(db, sql: "SELECT DISTINCT title FROM \(lineage)").map { TitleID($0) })
    }

    static func kinds(of title: TitleID, in db: Database) throws -> Set<SaveKind> {
        Set(try Int.fetchAll(db, sql: "SELECT DISTINCT slot FROM \(lineage) WHERE title = ?", arguments: [title.rawValue]).compactMap { SavePart(rawValue: $0)?.kind })
    }

    /// Every player's entries of a game wait for the cloud again: they are all in one file. Those
    /// that went to somebody else's history, from before a player had this identity, stay out of
    /// this one. Of an entry with no name nobody noted whose it was.
    static func appendAgain(_ title: TitleID, people: [UserSlot: PersonRef], in db: Database) throws {
        try db.execute(sql: "UPDATE \(lineage) SET appended = 0 WHERE title = ? AND (slot = ? OR person IS NULL)", arguments: [title.rawValue, SavePart.device.rawValue])
        for (slot, person) in people {
            try db.execute(sql: "UPDATE \(lineage) SET appended = 0 WHERE title = ? AND slot = ? AND person = ?", arguments: [title.rawValue, SavePart.player(slot).rawValue, person.rawValue])
        }
    }

    static func setPlayed(_ title: TitleID, by holder: String, in slot: UserSlot, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO \(played) (title, holder) VALUES (?, ?)", arguments: [title.rawValue, holder])
        guard holder == SaveRows.shared else { return }
        try db.execute(sql: "INSERT OR IGNORE INTO \(playedOffline) (title, slot) VALUES (?, ?)", arguments: [title.rawValue, slot.rawValue])
    }

    static func lastPlayed(_ title: TitleID, in db: Database) throws -> String? {
        try String.fetchOne(db, sql: "SELECT holder FROM \(played) WHERE title = ?", arguments: [title.rawValue])
    }

    static func isPlayedOffline(_ title: TitleID, in slot: UserSlot, in db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT 1 FROM \(playedOffline) WHERE title = ? AND slot = ?", arguments: [title.rawValue, slot.rawValue]) ?? false
    }

    static func forgetPlayedOffline(_ title: TitleID, in slot: UserSlot, in db: Database) throws {
        try db.execute(sql: "DELETE FROM \(playedOffline) WHERE title = ? AND slot = ?", arguments: [title.rawValue, slot.rawValue])
    }

    static func erase(_ slot: UserSlot, in db: Database) throws -> [String] {
        let folders = try String.fetchAll(db, sql: "SELECT folder FROM \(snapshot) WHERE slot = ?", arguments: [slot.rawValue])
        for table in [snapshot, lineage, current, leftOpen, playedOffline] {
            try db.execute(sql: "DELETE FROM \(table) WHERE slot = ?", arguments: [slot.rawValue])
        }
        return folders
    }
}
