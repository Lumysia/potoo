import Foundation
import GRDB
import PotooBurrow
import PotooInterface

enum PlayTables {
    static let record = "play_record"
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
}
