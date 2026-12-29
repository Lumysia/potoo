import Foundation
import GRDB
import PotooInterface

enum PlayersTables {
    static let players = "players"
    static let device = "players_device"

    static func migrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("players.v1") { db in
            try db.create(table: players) { table in
                table.primaryKey("id", .text)
                table.column("person", .text).unique()
                table.column("player", .blob).notNull()
            }
            try db.create(table: device) { table in
                table.primaryKey("key", .text)
                table.column("value", .text).notNull()
            }
        }
        migrator.registerMigration("players.v2") { db in
            guard try !all(db).isEmpty else { return }
            try setGuide(.inUse, db)
        }
        return migrator
    }

    static func all(_ db: Database) throws -> [Player] {
        try Data.fetchAll(db, sql: "SELECT player FROM \(players) ORDER BY rowid").map { try Wire.decode(Player.self, from: $0) }
    }

    static func insert(_ player: Player, _ db: Database) throws {
        try db.execute(sql: "INSERT INTO \(players) (id, person, player) VALUES (?, ?, ?)", arguments: [player.id.rawValue, player.person?.rawValue, try Wire.encode(player)])
    }

    static func save(_ player: Player, _ db: Database) throws {
        try db.execute(sql: "UPDATE \(players) SET person = ?, player = ? WHERE id = ?", arguments: [player.person?.rawValue, try Wire.encode(player), player.id.rawValue])
    }

    static func delete(_ player: PlayerID, _ db: Database) throws {
        try db.execute(sql: "DELETE FROM \(players) WHERE id = ?", arguments: [player.rawValue])
    }

    static func activeID(_ db: Database) throws -> PlayerID? {
        try value("active", db).map { PlayerID($0) }
    }

    static func setActive(_ player: PlayerID, _ db: Database) throws {
        try setValue(player.rawValue, for: "active", db)
    }

    static func asksAtLaunch(_ db: Database) throws -> Bool {
        try value("asks-at-launch", db) == "1"
    }

    static func setAsksAtLaunch(_ asks: Bool, _ db: Database) throws {
        try setValue(asks ? "1" : "0", for: "asks-at-launch", db)
    }

    static func guide(_ db: Database) throws -> GuideProgress {
        guard let kept = try value("guide", db) else { return GuideProgress() }
        return try Wire.decode(GuideProgress.self, from: Data(kept.utf8))
    }

    static func setGuide(_ progress: GuideProgress, _ db: Database) throws {
        try setValue(String(decoding: try Wire.encode(progress), as: UTF8.self), for: "guide", db)
    }

    private static func value(_ key: String, _ db: Database) throws -> String? {
        try String.fetchOne(db, sql: "SELECT value FROM \(device) WHERE key = ?", arguments: [key])
    }

    private static func setValue(_ value: String, for key: String, _ db: Database) throws {
        try db.execute(sql: "INSERT INTO \(device) (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", arguments: [key, value])
    }
}
