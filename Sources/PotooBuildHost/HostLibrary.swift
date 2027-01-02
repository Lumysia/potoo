import Foundation
import GRDB
import PotooInterface

/// What the host read in the game files and got from the shops: every row is about a file, by its
/// digest or its path, or about a game, and none about a build. So it is the host's own and stays
/// whichever folder builds go to.
enum HostLibrary {
    static func open(_ layout: HostLayout) throws(Reason) -> DatabaseQueue {
        try FileManager.default.createDirectory(at: layout.library, withIntermediateDirectories: true, reason: "host-library")
        return try HostDatabase.open(at: layout.libraryDatabase, migrator)
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("library.v1") { db in
            try db.create(table: SourceRow.databaseTableName) { t in
                t.primaryKey("digest", .text)
                t.column("size", .integer).notNull()
                t.column("name", .text).notNull()
                t.column("importedAt", .datetime).notNull()
                t.column("title", .text).indexed()
                t.column("kind", .text)
                t.column("version", .integer)
                t.column("isLayered", .boolean).notNull()
            }
            try db.create(table: SourceFileRow.databaseTableName) { t in
                t.primaryKey("path", .text)
                t.column("folder", .text).notNull().indexed()
                t.column("size", .integer).notNull()
                t.column("modified", .double).notNull()
                t.column("digest", .text).notNull().indexed()
            }
            try db.create(table: SourceEngineRow.databaseTableName) { t in
                t.column("source", .text).notNull()
                t.column("engine", .text).notNull()
                t.column("reads", .boolean).notNull()
                t.primaryKey(["source", "engine"])
            }
            try db.create(table: ControlRow.databaseTableName) { t in
                t.primaryKey("source", .text)
                t.column("covers", .blob).notNull()
                t.column("displayVersion", .text)
                t.column("names", .blob).notNull()
            }
            try db.create(table: ShopArtRow.databaseTableName) { t in
                t.column("title", .text).notNull()
                t.column("kind", .text).notNull()
                t.column("stored", .text)
                t.primaryKey(["title", "kind"])
            }
            try db.create(table: ImageRow.databaseTableName) { t in
                t.primaryKey("fileID", .text)
                t.column("stored", .text).notNull().indexed()
            }
        }
        return migrator
    }

    /// Takes over what an earlier Potoo kept beside the builds. What the library already knows
    /// stays, and art whose image is gone is left out, so that it is read again.
    static func takeOver(from builds: DatabaseQueue, _ layout: HostLayout, into library: DatabaseQueue) throws(Reason) {
        let (sources, files, engines, controls, art) = try builds.reading { db in
            (try SourceRow.fetchAll(db), try SourceFileRow.fetchAll(db), try SourceEngineRow.fetchAll(db), try ControlRow.fetchAll(db), try ShopArtRow.fetchAll(db))
        }
        let covers = Dictionary(uniqueKeysWithValues: controls.compactMap { row in
            (try? Wire.decode([String: CoverImage].self, from: row.covers)).map { (row.source, Set($0.values.map(\.digest))) }
        })
        let images = Set(covers.values.joined()).union(art.compactMap(\.stored).map { Digest($0) })
        for image in images where layout.chunks.contains(image) { _ = try layout.images.adopt(layout.chunks.url(of: image)) }
        try library.writing { db in
            for row in sources { try row.insert(db, onConflict: .ignore) }
            for row in files { try row.insert(db, onConflict: .ignore) }
            for row in engines { try row.insert(db, onConflict: .ignore) }
            for row in controls where covers[row.source]?.allSatisfy(layout.images.contains) == true { try row.insert(db, onConflict: .ignore) }
            for row in art where row.stored.map({ layout.images.contains(Digest($0)) }) ?? true { try row.insert(db, onConflict: .ignore) }
        }
        try builds.writing { db in try ChunkRow.filter(images.map(\.rawValue).contains(Column("stored"))).deleteAll(db) }
        for image in images { try layout.chunks.remove(image) }
    }
}
