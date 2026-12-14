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
                table.column("added", .datetime).notNull()
                table.column("person", .text).unique()
                table.column("player", .blob).notNull()
            }
            try db.create(table: device) { table in
                table.primaryKey("key", .text)
                table.column("value", .text).notNull()
            }
        }
        return migrator
    }

    static func all(_ db: Database) throws -> [Player] {
        try Data.fetchAll(db, sql: "SELECT player FROM \(players) ORDER BY added, id").map { try Wire.decode(Player.self, from: $0) }
    }

    static func insert(_ player: Player, _ db: Database) throws {
        try db.execute(sql: "INSERT INTO \(players) (id, added, person, player) VALUES (?, ?, ?, ?)", arguments: [player.id.rawValue, player.added, player.person?.rawValue, try Wire.encode(player)])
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

    private static func value(_ key: String, _ db: Database) throws -> String? {
        try String.fetchOne(db, sql: "SELECT value FROM \(device) WHERE key = ?", arguments: [key])
    }

    private static func setValue(_ value: String, for key: String, _ db: Database) throws {
        try db.execute(sql: "INSERT INTO \(device) (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", arguments: [key, value])
    }
}
