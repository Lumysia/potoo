import Foundation
import GRDB
import PotooInterface

/// Each step is one transaction and running it again changes nothing, so a run cut short finishes
/// at the next launch.
public enum LibraryMerge {
    public static func run(device: URL, players: [URL]) throws(Reason) {
        do {
            try FileManager.default.createDirectory(at: device.deletingLastPathComponent(), withIntermediateDirectories: true)
            let deviceDatabase = try DatabaseQueue(path: device.path)
            try deviceDatabase.write { db in try trimOldDevice(db) }
            try HomeMenu.migrator.migrate(deviceDatabase)
            for file in players where FileManager.default.fileExists(atPath: file.path) {
                let playerDatabase = try DatabaseQueue(path: file.path)
                guard let (entries, choices) = try playerDatabase.read({ db in try oldGames(db) }) else { continue }
                try deviceDatabase.write { db in try adopt(entries, choices, db) }
                try playerDatabase.write { db in try trimOldPlayer(db) }
            }
        } catch let reason as Reason {
            throw reason
        } catch {
            throw Reason(error)
        }
    }

    private struct Removal: Decodable {
        var removed: Bool?
    }

    private static func trimOldDevice(_ db: Database) throws {
        guard try db.tableExists("library_outbox") else { return }
        for (title, payload) in try Row.fetchAll(db, sql: "SELECT title, payload FROM library_entries").map({ ($0["title"] as String, $0["payload"] as Data) })
        where try Wire.decode(Removal.self, from: payload).removed == true {
            try db.execute(sql: "DELETE FROM library_entries WHERE title = ?", arguments: [title])
            try db.execute(sql: "DELETE FROM library_choices WHERE title = ?", arguments: [title])
        }
        for table in ["library_memberships", "library_outbox", "library_outbox_marks"] {
            try db.drop(table: table)
        }
    }

    private static func oldGames(_ db: Database) throws -> ([LibraryEntry], [TitleID: PlayChoice])? {
        guard try db.tableExists("library_entries") else { return nil }
        let payloads = try Data.fetchAll(db, sql: "SELECT payload FROM library_entries")
        let entries = try payloads.filter { try Wire.decode(Removal.self, from: $0).removed != true }.map { try Wire.decode(LibraryEntry.self, from: HomeMenu.localizingName(in: $0)) }
        let kept = Set(entries.map(\.title))
        return (entries, try HomeMenu.choices(db).filter { kept.contains($0.key) })
    }

    private static func adopt(_ entries: [LibraryEntry], _ choices: [TitleID: PlayChoice], _ db: Database) throws {
        let present = Set(try HomeMenu.entries(db).map(\.title))
        let chosen = try HomeMenu.choices(db)
        for entry in entries where !present.contains(entry.title) {
            try HomeMenu.store(entry, in: db)
        }
        for choice in choices.values where chosen[choice.title].map({ $0.chosen < choice.chosen }) ?? true {
            try HomeMenu.store(choice, in: db)
        }
    }

    private static func trimOldPlayer(_ db: Database) throws {
        try db.drop(table: "library_entries")
        try db.drop(table: "library_choices")
        let kept = CollectionMembership.descriptor.name
        try db.execute(sql: "DELETE FROM library_outbox WHERE kind != ?", arguments: [kept])
        try db.execute(sql: "DELETE FROM library_outbox_marks WHERE kind != ?", arguments: [kept])
    }
}
