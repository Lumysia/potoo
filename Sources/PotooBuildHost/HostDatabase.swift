import Foundation
import GRDB
import PotooInterface

struct ControlRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "control"

    var source: String
    var covers: Data
    var displayVersion: String?
    var names: Data
}

struct ShopArtRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "shopArt"

    var title: String
    var kind: ArtKind
    var stored: String?
}

struct SourceRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "source"
    var digest: String
    var size: Int64
    var name: String
    var importedAt: Date
    var title: String?
    var kind: SourceDescription.Kind?
    var version: Int64?
    var isLayered: Bool
}

extension SourceRow {
    init(digest: Digest, size: Int64, name: String, description: SourceDescription?) {
        self.init(digest: digest.rawValue, size: size, name: name, importedAt: Date(), title: description?.title.rawValue, kind: description?.kind, version: description?.version, isLayered: description?.isLayered ?? false)
    }
}

struct SourceEngineRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "sourceEngine"
    var source: String
    var engine: String
    var reads: Bool
}

extension SourceDescription.Kind: DatabaseValueConvertible {}

extension ArtKind: DatabaseValueConvertible {}

struct CodeModRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "codeMod"
    var digest: String
    var name: String
}

struct SourceFileRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "sourceFile"
    var path: String
    var folder: String
    var size: Int64
    var modified: Double
    var digest: String
}

struct BuildRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "build"
    var buildKey: String
    var manifestDigest: String
    var title: String
    var engine: String
    var engineCommit: String
    var platform: String
    var sources: String
    var artifact: Data
    var snapshot: String
    var finishedAt: Date
    var lastUsedAt: Date
}

/// Queued jobs run in this order, so a build never waits behind an archive.
enum JobKind: String, Codable, CaseIterable, DatabaseValueConvertible {
    case build, pipelines
}

enum JobState: String, Codable, DatabaseValueConvertible {
    case queued, running, built, failed, cancelled

    var isOpen: Bool { self == .queued || self == .running }
}

struct JobRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "job"
    var id: String
    var kind: JobKind = .build
    var architecture: String?
    var manifestDigest: String
    var manifest: Data
    var buildKey: String?
    var state: JobState
    var createdAt: Date
    var startedAt: Date?
    var finishedAt: Date?
    var clonedFrom: String?
    var wallSeconds: Double?
    var cpuSeconds: Double?
    var peakMemory: Int64?
    var failure: Data?
}

enum RequestState: String, Codable, DatabaseValueConvertible {
    case waiting, answered, cancelled
}

struct RequestRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "request"
    var id: String
    var person: String
    var job: String?
    var device: Data
    var receivedAt: Date
    var state: RequestState
    var build: String?
}

struct StepRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "step"
    var job: String
    var idx: Int
    var name: String
    var startedAt: Date
    var elapsedSeconds: Double
    var ok: Bool
    var warning: Bool
    var reused: Bool?
    var summary: String
}

struct ChunkRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "chunk"
    var fileID: String
    var stored: String
}

/// A game's cover or banner that is offered to devices.
struct ImageRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "image"
    var fileID: String
    var stored: String
}

struct PipelineWaiterRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "pipelineWaiter"
    var request: String
    var person: String
    var job: String?
    var state: RequestState
}

struct PipelineRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "pipeline"
    var key: String
    var chunk: Data
}

struct HeldRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "held"
    var device: String
    var digest: String
}

enum HostDatabase {
    /// The builds' own database. One that still holds what its host knew of game files hands that
    /// over to the library first.
    static func open(_ layout: HostLayout, library: DatabaseQueue) throws(Reason) -> DatabaseQueue {
        do {
            let queue = try DatabaseQueue(path: layout.database.path)
            if try queue.read({ db in try !migrator.appliedIdentifiers(db).contains("buildhost.library") }) {
                try migrator.migrate(queue, upTo: "buildhost.shop-art")
                try HostLibrary.takeOver(from: queue, layout, into: library)
            }
            try migrator.migrate(queue)
            return queue
        } catch let reason as Reason {
            throw reason
        } catch {
            throw Reason.unexpected.with(["operation": "open-database", "error": String(describing: error)])
        }
    }

    static func open(at url: URL, _ migrator: DatabaseMigrator) throws(Reason) -> DatabaseQueue {
        do {
            let queue = try DatabaseQueue(path: url.path)
            try migrator.migrate(queue)
            return queue
        } catch {
            throw Reason.unexpected.with(["operation": "open-database", "error": String(describing: error)])
        }
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("buildhost.v1") { db in
            try db.create(table: "source") { t in
                t.primaryKey("digest", .text)
                t.column("size", .integer).notNull()
                t.column("name", .text).notNull()
                t.column("importedAt", .datetime).notNull()
                t.column("title", .text).indexed()
                t.column("kind", .text)
                t.column("version", .integer)
            }
            try db.create(table: "build") { t in
                t.primaryKey("buildKey", .text)
                t.column("manifestDigest", .text).notNull().indexed()
                t.column("title", .text).notNull()
                t.column("engine", .text).notNull()
                t.column("engineCommit", .text).notNull()
                t.column("platform", .text).notNull()
                t.column("sources", .text).notNull()
                t.column("artifact", .blob).notNull()
                t.column("snapshot", .text).notNull()
                t.column("finishedAt", .datetime).notNull()
                t.column("lastUsedAt", .datetime).notNull()
            }
            try db.create(table: "job") { t in
                t.primaryKey("id", .text)
                t.column("kind", .text).notNull()
                t.column("architecture", .text)
                t.column("manifestDigest", .text).notNull().indexed()
                t.column("manifest", .blob).notNull()
                t.column("buildKey", .text)
                t.column("state", .text).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("startedAt", .datetime)
                t.column("finishedAt", .datetime)
                t.column("clonedFrom", .text)
                t.column("wallSeconds", .double)
                t.column("cpuSeconds", .double)
                t.column("peakMemory", .integer)
                t.column("failure", .blob)
            }
            try db.create(table: "request") { t in
                t.primaryKey("id", .text)
                t.column("person", .text).notNull()
                t.column("job", .text).indexed()
                t.column("device", .blob).notNull()
                t.column("receivedAt", .datetime).notNull()
                t.column("state", .text).notNull()
            }
            try db.create(table: "step") { t in
                t.column("job", .text).notNull()
                t.column("idx", .integer).notNull()
                t.column("name", .text).notNull()
                t.column("startedAt", .datetime).notNull()
                t.column("elapsedSeconds", .double).notNull()
                t.column("ok", .boolean).notNull()
                t.column("warning", .boolean).notNull()
                t.column("reused", .boolean)
                t.column("summary", .text).notNull()
                t.primaryKey(["job", "idx"])
            }
            try db.create(table: "outbox") { t in
                t.primaryKey("id", .text)
                t.column("person", .text).notNull()
                t.column("kind", .text).notNull()
                t.column("payload", .blob).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("handedOver", .boolean).notNull().indexed()
            }
            try db.create(table: "chunk") { t in
                t.primaryKey("fileID", .text)
                t.column("stored", .text).notNull().indexed()
            }
            try db.create(table: "pipelineWaiter") { t in
                t.primaryKey("request", .text)
                t.column("person", .text).notNull()
                t.column("job", .text).indexed()
                t.column("state", .text).notNull()
            }
            try db.create(table: "pipeline") { t in
                t.primaryKey("key", .text)
                t.column("chunk", .blob).notNull()
            }
            try db.create(table: "held") { t in
                t.column("device", .text).notNull()
                t.column("digest", .text).notNull()
                t.primaryKey(["device", "digest"])
            }
        }
        migrator.registerMigration("buildhost.art") { db in
            try db.create(table: "art") { t in
                t.primaryKey("source", .text)
                t.column("covers", .blob).notNull()
            }
        }
        migrator.registerMigration("buildhost.control") { db in
            try db.drop(table: "art")
            try db.create(table: "control") { t in
                t.primaryKey("source", .text)
                t.column("covers", .blob).notNull()
                t.column("displayVersion", .text)
            }
        }
        migrator.registerMigration("buildhost.banner") { db in
            try db.create(table: "banner") { t in
                t.primaryKey("title", .text)
                t.column("stored", .text)
            }
        }
        migrator.registerMigration("buildhost.source-files") { db in
            try db.create(table: "sourceFile") { t in
                t.primaryKey("path", .text)
                t.column("folder", .text).notNull().indexed()
                t.column("size", .integer).notNull()
                t.column("modified", .double).notNull()
                t.column("digest", .text).notNull().indexed()
            }
        }
        migrator.registerMigration("buildhost.names") { db in
            try db.drop(table: "control")
            try db.create(table: "control") { t in
                t.primaryKey("source", .text)
                t.column("covers", .blob).notNull()
                t.column("displayVersion", .text)
                t.column("names", .blob).notNull()
            }
        }
        migrator.registerMigration("buildhost.outbox") { db in
            try db.rename(table: "outbox", to: "delivered")
            try db.create(table: "outbox") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("person", .text).notNull()
                t.column("kind", .text).notNull()
                t.column("payload", .blob).notNull()
            }
            try db.execute(sql: "INSERT INTO outbox (person, kind, payload) SELECT person, kind, payload FROM delivered WHERE handedOver = 0 ORDER BY createdAt, rowid")
            try db.drop(table: "delivered")
        }
        migrator.registerMigration("buildhost.code-mods") { db in
            try db.create(table: "codeMod") { t in
                t.primaryKey("digest", .text)
                t.column("name", .text).notNull()
            }
            try db.execute(sql: "INSERT INTO codeMod (digest, name) SELECT digest, name FROM source WHERE title IS NULL")
        }
        migrator.registerMigration("buildhost.engines") { db in
            try db.create(table: "sourceEngine") { t in
                t.column("source", .text).notNull()
                t.column("engine", .text).notNull()
                t.column("reads", .boolean).notNull()
                t.primaryKey(["source", "engine"])
            }
            try db.execute(sql: "INSERT INTO sourceEngine (source, engine, reads) SELECT digest, 'nxnative', title IS NOT NULL FROM source")
        }
        migrator.registerMigration("buildhost.handed-out") { db in
            try db.alter(table: "request") { t in t.add(column: "build", .text) }
            try db.execute(sql: "UPDATE request SET build = (SELECT buildKey FROM job WHERE job.id = request.job AND job.state = 'built') WHERE state = 'answered'")
        }
        migrator.registerMigration("buildhost.layered") { db in
            try db.alter(table: "source") { t in t.add(column: "isLayered", .boolean).notNull().defaults(to: false) }
        }
        migrator.registerMigration("buildhost.shop-art") { db in
            try db.create(table: "shopArt") { t in
                t.column("title", .text).notNull()
                t.column("kind", .text).notNull()
                t.column("stored", .text)
                t.primaryKey(["title", "kind"])
            }
            try db.execute(sql: "INSERT INTO shopArt (title, kind, stored) SELECT title, 'banner', stored FROM banner WHERE stored IS NOT NULL")
            try db.drop(table: "banner")
        }
        migrator.registerMigration("buildhost.library") { db in
            for table in ["source", "sourceFile", "sourceEngine", "control", "shopArt"] { try db.drop(table: table) }
        }
        return migrator
    }
}

extension DatabaseQueue {
    func reading<T>(_ body: (Database) throws -> T) throws(Reason) -> T {
        do {
            return try read(body)
        } catch let reason as Reason {
            throw reason
        } catch {
            throw Reason.unexpected.with(["operation": "database-read", "error": String(describing: error)])
        }
    }

    @discardableResult
    func writing<T>(_ body: (Database) throws -> T) throws(Reason) -> T {
        do {
            return try write(body)
        } catch let reason as Reason {
            throw reason
        } catch {
            throw Reason.unexpected.with(["operation": "database-write", "error": String(describing: error)])
        }
    }
}
