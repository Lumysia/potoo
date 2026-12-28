import Foundation
import GRDB
import PotooInterface

public actor HomeMenu: DeviceGames {
    private let database: any DatabaseWriter
    let hub = EventHub<LibraryChange>()

    static let log = Log("library")

    public init(_ database: any DatabaseWriter) throws(Reason) {
        self.database = database
        do {
            try Self.migrator.migrate(database)
        } catch {
            throw Reason(error)
        }
    }

    func games() async throws(Reason) -> (entries: [LibraryEntry], choices: [TitleID: PlayChoice]) {
        do {
            return try await database.read { db in (try Self.entries(db), try Self.choices(db)) }
        } catch {
            throw Reason(error)
        }
    }

    func has(_ title: TitleID) async throws(Reason) -> Bool {
        do {
            return try await database.read { db in try Self.entry(title, in: db) != nil }
        } catch {
            throw Reason(error)
        }
    }

    public func name(of title: TitleID) async -> LocalizedText? {
        (try? await database.read { db in try Self.entry(title, in: db) })?.name
    }

    public func add(_ game: HostGame, from host: PersonRef) async throws(Reason) {
        let entry = LibraryEntry(title: game.title, name: game.name, host: host, added: Date())
        try await write { db in try Self.store(entry, in: db) }
        hub.send(.items)
    }

    public func update(from games: [HostGame], on host: PersonRef) async throws(Reason) {
        let names = Dictionary(games.map { ($0.title, $0.name) }, uniquingKeysWith: { first, _ in first })
        let renamed: Bool
        do {
            renamed = try await database.write { db in
                var renamed = false
                for var entry in try Self.entries(db) where entry.host == host {
                    guard let name = names[entry.title], name != entry.name else { continue }
                    entry.name = name
                    try Self.store(entry, in: db)
                    renamed = true
                }
                return renamed
            }
        } catch {
            throw Reason(error)
        }
        if renamed { hub.send(.items) }
    }

    public func remove(_ title: TitleID) async throws(Reason) {
        try await write { db in
            guard try Self.entry(title, in: db) != nil else { throw Reason.notFound }
            try db.execute(sql: "DELETE FROM library_entries WHERE title = ?", arguments: [title.rawValue])
            try db.execute(sql: "DELETE FROM library_choices WHERE title = ?", arguments: [title.rawValue])
        }
        hub.send(.items)
    }

    public func choice(for title: TitleID) async -> PlayChoice? {
        await Self.log.attempt("read-choice") { try await database.read { db in try Self.choices(db)[title] } } ?? nil
    }

    public func choose(_ choice: PlayChoice) async throws(Reason) {
        try await write { db in
            guard try Self.entry(choice.title, in: db) != nil else { throw Reason.notFound }
            try Self.store(choice, in: db)
        }
        hub.send(.choice(choice.title))
    }

    public nonisolated func changes() -> AsyncStream<LibraryChange> {
        hub.subscribe()
    }

    private func write(_ change: @escaping @Sendable (Database) throws -> Void) async throws(Reason) {
        do {
            try await database.write(change)
        } catch {
            throw Reason(error)
        }
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("library.v1") { db in
            try db.create(table: "library_entries") { table in
                table.primaryKey("title", .text)
                table.column("payload", .blob).notNull()
            }
            try db.create(table: "library_choices") { table in
                table.primaryKey("title", .text)
                table.column("payload", .blob).notNull()
            }
        }
        migrator.registerMigration("library.localized-names") { db in
            for row in try Row.fetchAll(db, sql: "SELECT title, payload FROM library_entries") {
                let title: String = row["title"]
                let entry = try Self.localizingName(in: row["payload"])
                try db.execute(sql: "UPDATE library_entries SET payload = ? WHERE title = ?", arguments: [entry, title])
            }
        }
        return migrator
    }

    static func localizingName(in payload: Data) throws -> Data {
        guard var entry = try JSONSerialization.jsonObject(with: payload) as? [String: Any], let name = entry["name"] as? String else { return payload }
        entry["name"] = ["values": ["en": name]]
        return try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    static func entries(_ db: Database) throws -> [LibraryEntry] {
        try Data.fetchAll(db, sql: "SELECT payload FROM library_entries ORDER BY title").map { try Wire.decode(LibraryEntry.self, from: $0) }
    }

    static func choices(_ db: Database) throws -> [TitleID: PlayChoice] {
        let choices = try Data.fetchAll(db, sql: "SELECT payload FROM library_choices").map { try Wire.decode(PlayChoice.self, from: $0) }
        return Dictionary(choices.map { ($0.title, $0) }) { first, _ in first }
    }

    private static func entry(_ title: TitleID, in db: Database) throws -> LibraryEntry? {
        try Data.fetchOne(db, sql: "SELECT payload FROM library_entries WHERE title = ?", arguments: [title.rawValue]).map { try Wire.decode(LibraryEntry.self, from: $0) }
    }

    static func store(_ entry: LibraryEntry, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO library_entries (title, payload) VALUES (?, ?)", arguments: [entry.title.rawValue, try Wire.encode(entry)])
    }

    static func store(_ choice: PlayChoice, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO library_choices (title, payload) VALUES (?, ?)", arguments: [choice.title.rawValue, try Wire.encode(choice)])
    }
}
