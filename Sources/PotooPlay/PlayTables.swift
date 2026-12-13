import Foundation
import GRDB
import PotooBurrow
import PotooInterface

enum PlayTables {
    static let record = "play_record"
    static let session = "play_session"
    static let outbox = RecordOutbox(module: "play", kinds: [PlayRecord.self, FriendActivity.self])

    static func migrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("play.v1") { db in
            try outbox.create(in: db)
            try db.create(table: record) { table in
                table.primaryKey("session", .text)
                table.column("title", .text).notNull().indexed()
                table.column("ended", .datetime).notNull()
                table.column("record", .blob).notNull()
            }
            try db.create(table: session) { table in
                table.primaryKey("session", .text)
                table.column("clean", .boolean).notNull()
            }
        }
        return migrator
    }

    /// Stores a settled session once; false when it was already settled.
    static func insert(_ record: PlayRecord, in db: Database) throws -> Bool {
        try db.execute(
            sql: "INSERT OR IGNORE INTO \(PlayTables.record) (session, title, ended, record) VALUES (?, ?, ?, ?)",
            arguments: [record.session.rawValue, record.title.rawValue, record.ended, try Wire.encode(record)]
        )
        return db.changesCount > 0
    }

    static func records(of title: TitleID?, in db: Database) throws -> [PlayRecord] {
        let sql = "SELECT record FROM \(PlayTables.record) \(title == nil ? "" : "WHERE title = ?") ORDER BY ended DESC"
        return try Data.fetchAll(db, sql: sql, arguments: title.map { [$0.rawValue] } ?? []).map { try Wire.decode(PlayRecord.self, from: $0) }
    }

    /// Writes down what a session started with, before the engine starts it, so following it
    /// again after an app restart doesn't depend on what the settings say by then.
    static func started(_ session: SessionID, clean: Bool, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO \(PlayTables.session) (session, clean) VALUES (?, ?)", arguments: [session.rawValue, clean])
    }

    /// Whether the session ran clean, as written when it started; false when nothing was written.
    static func ranClean(_ session: SessionID, in db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT clean FROM \(PlayTables.session) WHERE session = ?", arguments: [session.rawValue]) ?? false
    }

    static func forget(_ session: SessionID, in db: Database) throws {
        try db.execute(sql: "DELETE FROM \(PlayTables.session) WHERE session = ?", arguments: [session.rawValue])
    }
}

extension Collection where Element == PlayRecord {
    /// Time from first frame to end across every session, with time played on two devices at
    /// once counted once.
    public var playTime: Duration {
        let spans = compactMap { record in record.playable.map { ($0, record.ended) } }.sorted { $0.0 < $1.0 }
        var total: TimeInterval = 0
        var reach: Date?
        for (start, end) in spans {
            let from = Swift.max(start, reach ?? start)
            if end > from { total += end.timeIntervalSince(from) }
            reach = Swift.max(reach ?? end, end)
        }
        return .milliseconds(Int64((total * 1000).rounded()))
    }
}
