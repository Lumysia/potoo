import Foundation
import GRDB
import PotooInterface
import PotooLibrary
import Testing

struct LibraryMergeTests {
    let host: PersonRef = "host-1"
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("library-merge-\(UUID().uuidString)", isDirectory: true)

    var device: URL { folder.appendingPathComponent("Databases/library.sqlite") }

    func player(_ name: String) -> URL {
        folder.appendingPathComponent("Players/\(name)/Databases/library.sqlite")
    }

    private struct OldEntry: Encodable {
        var title: TitleID
        var name: String
        var host: PersonRef
        var added: Date
        var removed: Bool
    }

    func choice(_ title: TitleID, update: Digest, at seconds: TimeInterval) -> PlayChoice {
        PlayChoice(title: title, host: host, base: "sha256:base", update: update, chosen: Date(timeIntervalSince1970: seconds))
    }

    func makeOldLibrary(at file: URL, games: [(TitleID, removed: Bool)], choices: [PlayChoice], favourites: [TitleID] = [], pending: Bool = false) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let database = try DatabaseQueue(path: file.path)
        try database.write { db in
            try db.execute(sql: """
                CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
                INSERT INTO grdb_migrations VALUES ('library.v1');
                CREATE TABLE library_entries (title TEXT NOT NULL PRIMARY KEY, payload BLOB NOT NULL);
                CREATE TABLE library_memberships (collection TEXT NOT NULL, title TEXT NOT NULL, PRIMARY KEY (collection, title));
                CREATE TABLE library_choices (title TEXT NOT NULL PRIMARY KEY, payload BLOB NOT NULL);
                CREATE TABLE library_outbox (id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, key TEXT NOT NULL, operation TEXT NOT NULL, payload BLOB NOT NULL);
                CREATE TABLE library_outbox_marks (kind TEXT NOT NULL, key TEXT NOT NULL, mark INTEGER NOT NULL, PRIMARY KEY (kind, key));
                """)
            for (title, removed) in games {
                let entry = OldEntry(title: title, name: "Game \(title)", host: host, added: Date(timeIntervalSince1970: 10), removed: removed)
                try db.execute(sql: "INSERT INTO library_entries VALUES (?, ?)", arguments: [title.rawValue, try Wire.encode(entry)])
                if pending {
                    try db.execute(sql: "INSERT INTO library_outbox (kind, key, operation, payload) VALUES ('potoo.library-entry', ?, 'write', ?)", arguments: [title.rawValue, try Wire.encode(entry)])
                }
            }
            for choice in choices {
                try db.execute(sql: "INSERT INTO library_choices VALUES (?, ?)", arguments: [choice.title.rawValue, try Wire.encode(choice)])
            }
            for title in favourites {
                try db.execute(sql: "INSERT INTO library_memberships VALUES (?, ?)", arguments: [CollectionMembership.favorites, title.rawValue])
            }
        }
    }

    @Test func playersLibrariesBecomeTheDevicesAndFavouritesStayWithTheirPlayer() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let shared: TitleID = "0100000000010000"
        let onlySecond: TitleID = "0100000000020000"
        try makeOldLibrary(at: device, games: [(shared, false), ("0100000000090000", true)], choices: [choice(shared, update: "sha256:old", at: 1)])
        try makeOldLibrary(at: player("a"), games: [(shared, false)], choices: [choice(shared, update: "sha256:new", at: 3)], favourites: [shared], pending: true)
        try makeOldLibrary(at: player("b"), games: [(shared, false), (onlySecond, false)], choices: [choice(shared, update: "sha256:mid", at: 2), choice(onlySecond, update: "sha256:b", at: 2)])

        try LibraryMerge.run(device: device, players: [player("a"), player("b"), player("never-opened")])
        try LibraryMerge.run(device: device, players: [player("a"), player("b")])

        let deviceDatabase = try DatabaseQueue(path: device.path)
        let first = try Library(games: try HomeMenu(deviceDatabase), player: try DatabaseQueue(path: player("a").path))
        let second = try Library(games: try HomeMenu(deviceDatabase), player: try DatabaseQueue(path: player("b").path))
        #expect(try await first.items().map(\.entry.title) == [shared, onlySecond])
        #expect(await second.choice(for: shared)?.update == "sha256:new")
        #expect(await second.choice(for: onlySecond)?.update == "sha256:b")
        #expect(await first.item(shared)?.isFavorite == true)
        #expect(await second.item(shared)?.isFavorite == false)
        let left = try await DatabaseQueue(path: player("a").path).read { db in
            (try db.tableExists("library_entries"), try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM library_outbox"))
        }
        #expect(left.0 == false)
        #expect(left.1 == 0)
    }

    @Test func aMovedDeviceIsLeftAsItIs() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: player("a").deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: device.deletingLastPathComponent(), withIntermediateDirectories: true)
        let library = try Library(games: try HomeMenu(try DatabaseQueue(path: device.path)), player: try DatabaseQueue(path: player("a").path))
        try await library.add(HostGame(title: "0100000000010000", name: "Mountain Trail", base: "sha256:base", versions: []), from: host)
        try await library.setMember("0100000000010000", of: CollectionMembership.favorites, true)

        try LibraryMerge.run(device: device, players: [player("a")])

        let reopened = try Library(games: try HomeMenu(try DatabaseQueue(path: device.path)), player: try DatabaseQueue(path: player("a").path))
        #expect(try await reopened.items().map(\.isFavorite) == [true])
    }
}
