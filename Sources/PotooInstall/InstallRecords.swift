import Foundation
import GRDB
import PotooBurrow
import PotooInterface

/// What is installed for one game on this device.
struct InstallRecord: Codable, Hashable, Sendable {
    struct Build: Codable, Hashable, Sendable {
        var request: BuildRequestID
        var host: PersonID
        var artifact: ArtifactManifest
    }

    var title: TitleID
    var current: Build?
    var awaitingFirstLaunch: Bool
    /// The last build that reached a first frame, kept while `current` hasn't.
    var fallback: Build?
    /// Why the newest build was dropped for the fallback; cleared by the next preparation.
    var rolledBack: Reason?

    var builds: [Build] { [current, fallback].compactMap { $0 } }
    var isEmpty: Bool { current == nil && fallback == nil }
}

/// A build on its way: the request, fixed once made, and how far it got.
struct PreparationRecord: Codable, Hashable, Sendable {
    var request: BuildRequest
    var host: PersonID
    var submitted: Bool
    var artifact: ArtifactManifest?
    var failure: Reason?

    var title: TitleID { request.manifest.title }
}

/// The install module's tables. Every function runs inside the caller's transaction.
enum InstallTables {
    static let outbox = RecordOutbox(module: "install", kinds: [InstallIntent.self])

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("install.v1") { db in
            for table in ["install_records", "install_preparations", "install_cursors"] {
                try db.create(table: table) { table in
                    table.primaryKey("title", .text)
                    table.column("payload", .blob).notNull()
                }
            }
            try db.create(table: "install_intents") { table in
                table.primaryKey("key", .text)
                table.column("payload", .blob).notNull()
            }
            try db.create(table: "install_held") { table in
                table.primaryKey("host", .text)
            }
            try outbox.create(in: db)
        }
        return migrator
    }

    static func records(_ db: Database) throws -> [InstallRecord] {
        try all(InstallRecord.self, "install_records", db)
    }

    static func record(_ title: TitleID, _ db: Database) throws -> InstallRecord? {
        try one(InstallRecord.self, "install_records", title, db)
    }

    static func save(_ record: InstallRecord, _ db: Database) throws {
        if record.isEmpty {
            try delete("install_records", record.title, db)
        } else {
            try put(record, "install_records", record.title, db)
        }
    }

    static func preparations(_ db: Database) throws -> [PreparationRecord] {
        try all(PreparationRecord.self, "install_preparations", db)
    }

    static func preparation(_ title: TitleID, _ db: Database) throws -> PreparationRecord? {
        try one(PreparationRecord.self, "install_preparations", title, db)
    }

    static func save(_ preparation: PreparationRecord, _ db: Database) throws {
        try put(preparation, "install_preparations", preparation.title, db)
    }

    static func deletePreparation(_ title: TitleID, _ db: Database) throws {
        try delete("install_preparations", title, db)
    }

    /// The play choice this device last acted on for a game; a library choice that differs is new.
    static func cursor(_ title: TitleID, _ db: Database) throws -> PlayChoice? {
        try one(PlayChoice.self, "install_cursors", title, db)
    }

    static func setCursor(_ choice: PlayChoice?, for title: TitleID, _ db: Database) throws {
        if let choice {
            try put(choice, "install_cursors", title, db)
        } else {
            try delete("install_cursors", title, db)
        }
    }

    static func intents(_ db: Database) throws -> [InstallIntent] {
        try Data.fetchAll(db, sql: "SELECT payload FROM install_intents").map { try Wire.decode(InstallIntent.self, from: $0) }
    }

    static func storeIntent(_ intent: InstallIntent, _ db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO install_intents (key, payload) VALUES (?, ?)", arguments: [intent.recordKey, try Wire.encode(intent)])
    }

    static func markHeldChanged(_ hosts: some Sequence<PersonID>, _ db: Database) throws {
        for host in hosts {
            try db.execute(sql: "INSERT OR IGNORE INTO install_held (host) VALUES (?)", arguments: [host.rawValue])
        }
    }

    static func heldChanged(_ db: Database) throws -> [PersonID] {
        try String.fetchAll(db, sql: "SELECT host FROM install_held ORDER BY host").map { PersonID($0) }
    }

    static func clearHeldChanged(_ host: PersonID, _ db: Database) throws {
        try db.execute(sql: "DELETE FROM install_held WHERE host = ?", arguments: [host.rawValue])
    }

    private static func all<Value: Decodable>(_ type: Value.Type, _ table: String, _ db: Database) throws -> [Value] {
        try Data.fetchAll(db, sql: "SELECT payload FROM \(table) ORDER BY title").map { try Wire.decode(type, from: $0) }
    }

    private static func one<Value: Decodable>(_ type: Value.Type, _ table: String, _ title: TitleID, _ db: Database) throws -> Value? {
        try Data.fetchOne(db, sql: "SELECT payload FROM \(table) WHERE title = ?", arguments: [title.rawValue]).map { try Wire.decode(type, from: $0) }
    }

    private static func put(_ value: some Encodable, _ table: String, _ title: TitleID, _ db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO \(table) (title, payload) VALUES (?, ?)", arguments: [title.rawValue, try Wire.encode(value)])
    }

    private static func delete(_ table: String, _ title: TitleID, _ db: Database) throws {
        try db.execute(sql: "DELETE FROM \(table) WHERE title = ?", arguments: [title.rawValue])
    }
}
