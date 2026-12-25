import Foundation
import GRDB
import PotooBurrow
import PotooInterface

struct InstallRecord: Codable, Hashable, Sendable {
    struct Build: Codable, Hashable, Sendable {
        var request: BuildRequestID
        var host: PersonRef
        var artifact: ArtifactManifest
        var extras: [Chunk] = []
        var choice: PlayChoice?
        var contents: BuildContents?

        mutating func add(_ chunk: Chunk) {
            if !extras.contains(chunk) { extras.append(chunk) }
        }

        func joined(for device: DeviceInfo) -> [Chunk] {
            extras.filter { $0.variant == nil || $0.variant == device.gpuArchitecture }
        }

        func chunks(for device: DeviceInfo) -> [Chunk] {
            var seen: Set<Digest> = []
            let all = artifact.chunks(for: device) + joined(for: device)
            return all.filter { seen.insert($0.digest).inserted }.sorted { $0.digest < $1.digest }
        }
    }

    var title: TitleID
    var current: Build?
    var awaitingFirstLaunch: Bool
    var fallback: Build?
    var rolledBack: Reason?
    var pendingRollback: Reason?

    init(title: TitleID, current: Build? = nil, awaitingFirstLaunch: Bool = false, fallback: Build? = nil) {
        self.title = title
        self.current = current
        self.awaitingFirstLaunch = awaitingFirstLaunch
        self.fallback = fallback
    }

    mutating func rollBack(recording reason: Reason?) {
        guard let fallback else { return }
        current = fallback
        self.fallback = nil
        awaitingFirstLaunch = false
        rolledBack = reason
        pendingRollback = nil
    }

    var builds: [Build] { [current, fallback].compactMap { $0 } }
    var requests: Set<BuildRequestID> { Set(builds.map(\.request)) }
    var isEmpty: Bool { current == nil && fallback == nil }
}

struct PreparationRecord: Codable, Hashable, Sendable {
    var request: BuildRequest
    var host: PersonRef
    var choice: PlayChoice
    var contents: BuildContents?
    var submitted: Bool
    var artifact: ArtifactManifest?
    var failure: Reason?
    var inherited: Set<Digest>?

    init(request: BuildRequest, host: PersonRef, choice: PlayChoice, contents: BuildContents?) {
        self.request = request
        self.host = host
        self.choice = choice
        self.contents = contents
        submitted = false
    }

    var title: TitleID { request.manifest.title }
    var isRunning: Bool { failure == nil }

    func digests(for device: DeviceInfo) -> Set<Digest> {
        artifact.map { Set($0.uniqueChunks(for: device).map(\.digest)) } ?? inherited ?? []
    }
}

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
            try db.create(table: "install_retired") { table in
                table.primaryKey("request", .text)
                table.column("payload", .blob).notNull()
            }
            try db.create(table: "install_archives") { table in
                table.primaryKey("request", .text)
                table.column("payload", .blob).notNull()
            }
            try db.create(table: "install_cache_clears") { table in
                table.primaryKey("title", .text)
            }
            try db.create(table: "install_held") { table in
                table.primaryKey("host", .text)
                table.column("revision", .integer).notNull()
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

    static func recordOrEmpty(_ title: TitleID, _ db: Database) throws -> InstallRecord {
        try record(title, db) ?? InstallRecord(title: title)
    }

    /// Marks every host whose builds here change, so that host hears which of its chunks this
    /// device keeps.
    static func save(_ record: InstallRecord, _ db: Database) throws {
        let before = try recordOrEmpty(record.title, db)
        let changed = Set(before.builds).symmetricDifference(record.builds)
        try markHeldChanged(changed.map(\.host), db)
        for build in Set(before.builds).subtracting(record.builds) {
            try db.execute(sql: "INSERT OR REPLACE INTO install_retired (request, payload) VALUES (?, ?)", arguments: [build.request.rawValue, try Wire.encode(build)])
        }
        for build in record.builds {
            try db.execute(sql: "DELETE FROM install_retired WHERE request = ?", arguments: [build.request.rawValue])
        }
        if record.isEmpty {
            try delete("install_records", record.title, db)
        } else {
            try put(record, "install_records", record.title, db)
        }
    }

    static func archives(_ db: Database) throws -> [(request: BuildRequestID, chunk: Chunk)] {
        try Row.fetchAll(db, sql: "SELECT request, payload FROM install_archives").map { (BuildRequestID($0["request"] as String), try Wire.decode(Chunk.self, from: $0["payload"])) }
    }

    static func storeArchive(_ chunk: Chunk, for request: BuildRequestID, _ db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO install_archives (request, payload) VALUES (?, ?)", arguments: [request.rawValue, try Wire.encode(chunk)])
    }

    static func deleteArchive(_ request: BuildRequestID, _ db: Database) throws {
        try db.execute(sql: "DELETE FROM install_archives WHERE request = ?", arguments: [request.rawValue])
    }

    static func cacheClears(_ db: Database) throws -> [TitleID] {
        try String.fetchAll(db, sql: "SELECT title FROM install_cache_clears").map { TitleID($0) }
    }

    static func setCacheClear(_ title: TitleID, _ pending: Bool, _ db: Database) throws {
        if pending {
            try db.execute(sql: "INSERT OR IGNORE INTO install_cache_clears (title) VALUES (?)", arguments: [title.rawValue])
        } else {
            try db.execute(sql: "DELETE FROM install_cache_clears WHERE title = ?", arguments: [title.rawValue])
        }
    }

    static func retired(_ db: Database) throws -> [InstallRecord.Build] {
        try Data.fetchAll(db, sql: "SELECT payload FROM install_retired ORDER BY request").map { try Wire.decode(InstallRecord.Build.self, from: $0) }
    }

    static func deleteRetired(_ request: BuildRequestID, _ db: Database) throws {
        try db.execute(sql: "DELETE FROM install_retired WHERE request = ?", arguments: [request.rawValue])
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

    static func intent(_ key: String, _ db: Database) throws -> InstallIntent? {
        try Data.fetchOne(db, sql: "SELECT payload FROM install_intents WHERE key = ?", arguments: [key]).map { try Wire.decode(InstallIntent.self, from: $0) }
    }

    static func storeIntent(_ intent: InstallIntent, _ db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO install_intents (key, payload) VALUES (?, ?)", arguments: [intent.recordKey, try Wire.encode(intent)])
    }

    static func writeIntent(_ intent: InstallIntent, _ db: Database) throws {
        try storeIntent(intent, db)
        try outbox.write(intent, in: db)
    }

    static func markHeldChanged(_ hosts: some Sequence<PersonRef>, _ db: Database) throws {
        for host in Set(hosts) {
            try db.execute(
                sql: "INSERT INTO install_held (host, revision) VALUES (?, 1) ON CONFLICT(host) DO UPDATE SET revision = revision + 1",
                arguments: [host.rawValue]
            )
        }
    }

    static func heldChanged(_ db: Database) throws -> [(host: PersonRef, revision: Int64)] {
        try Row.fetchAll(db, sql: "SELECT host, revision FROM install_held ORDER BY host").map { (PersonRef($0["host"] as String), $0["revision"]) }
    }

    static func clearHeldChanged(_ host: PersonRef, revision: Int64, _ db: Database) throws {
        try db.execute(sql: "DELETE FROM install_held WHERE host = ? AND revision = ?", arguments: [host.rawValue, revision])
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

extension ArtifactManifest {
    func uniqueChunks(for device: DeviceInfo) -> [Chunk] {
        var seen: Set<Digest> = []
        return chunks(for: device).filter { seen.insert($0.digest).inserted }.sorted { $0.digest < $1.digest }
    }
}
