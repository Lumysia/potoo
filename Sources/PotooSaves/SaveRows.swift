import Foundation
import GRDB
import PotooBurrow
import PotooInterface

/// The history as one player has it: every player's own saves, and of the device's saves the one
/// kept for them. Players without an identity share theirs.
struct SaveRows: Sendable {
    static let shared = ""
    /// Rows from before the device's saves named a holder, until the first player is known.
    static let undecided = "?"

    let holder: String

    init(holder: String) {
        self.holder = holder
    }

    init(of person: PersonRef?) {
        holder = person?.rawValue ?? Self.shared
    }

    var person: PersonRef? { holder == Self.shared ? nil : PersonRef(holder) }

    func holder(of part: SavePart) -> String {
        part == .device ? holder : Self.shared
    }

    /// Whose the rows that name nobody are, decided once for the device.
    static func first(in db: Database) throws -> SaveRows? {
        try String.fetchOne(db, sql: "SELECT holder FROM \(SavesTables.first)").map(SaveRows.init(holder:))
    }

    static func setFirst(_ first: SaveRows, in db: Database) throws -> SaveRows {
        if let decided = try self.first(in: db) { return decided }
        try db.execute(sql: "INSERT INTO \(SavesTables.first) (holder) VALUES (?)", arguments: [first.holder])
        for table in [SavesTables.snapshot, SavesTables.lineage, SavesTables.current] {
            try db.execute(sql: "UPDATE \(table) SET holder = ? WHERE holder = ?", arguments: [first.holder, undecided])
        }
        if first.holder == shared {
            try db.execute(
                sql: "INSERT OR IGNORE INTO \(SavesTables.playedOffline) (title, slot) SELECT DISTINCT title, ? FROM \(SavesTables.lineage) WHERE slot = ?",
                arguments: [UserSlot.primary.rawValue, SavePart.device.rawValue]
            )
        }
        return first
    }

    func entries(of title: TitleID, part: SavePart, in db: Database) throws -> [SaveLineageEntry] {
        try Data.fetchAll(db, sql: "SELECT entry FROM \(SavesTables.lineage) WHERE title = ? AND slot = ? AND holder = ?", arguments: [title.rawValue, part.rawValue, holder(of: part)])
            .map { try Wire.decode(SaveLineageEntry.self, from: $0) }
    }

    func unappended(in db: Database) throws -> [SaveLineageEntry] {
        try Data.fetchAll(db, sql: "SELECT entry FROM \(SavesTables.lineage) WHERE appended = 0 AND holder = CASE slot WHEN ? THEN ? ELSE ? END", arguments: [SavePart.device.rawValue, holder, Self.shared])
            .map { try Wire.decode(SaveLineageEntry.self, from: $0) }
    }

    func setAppended(_ entry: SaveLineageEntry, in db: Database) throws {
        try db.execute(sql: "UPDATE \(SavesTables.lineage) SET appended = 1 WHERE id = ? AND holder = ?", arguments: [entry.id, holder(of: entry.part)])
    }

    func appendAgain(_ title: TitleID, part: SavePart, in db: Database) throws {
        try db.execute(sql: "UPDATE \(SavesTables.lineage) SET appended = 0 WHERE title = ? AND slot = ? AND holder = ?", arguments: [title.rawValue, part.rawValue, holder(of: part)])
    }

    func insert(_ entry: SaveLineageEntry, in db: Database) throws {
        try record(entry, kept: false, in: db)
        try setCurrent(entry, in: db)
    }

    func record(_ entry: SaveLineageEntry, kept: Bool, in db: Database) throws {
        try db.execute(
            sql: "INSERT OR IGNORE INTO \(SavesTables.lineage) (id, holder, title, slot, entry, appended, kept) VALUES (?, ?, ?, ?, ?, 0, ?)",
            arguments: [entry.id, holder(of: entry.part), entry.title.rawValue, entry.part.rawValue, try Wire.encode(entry), kept]
        )
    }

    /// Whether the version of an entry is among the backups; nil when there is no such entry.
    func isKept(_ entry: String, of part: SavePart, in db: Database) throws -> Bool? {
        try Bool.fetchOne(db, sql: "SELECT kept FROM \(SavesTables.lineage) WHERE id = ? AND holder = ?", arguments: [entry, holder(of: part)])
    }

    func setKept(_ entry: String, of part: SavePart, in db: Database) throws {
        try db.execute(sql: "UPDATE \(SavesTables.lineage) SET kept = 1 WHERE id = ? AND holder = ?", arguments: [entry, holder(of: part)])
    }

    func setCurrent(_ entry: SaveLineageEntry, in db: Database) throws {
        try setCurrent(entry.id, of: entry.title, part: entry.part, in: db)
    }

    func setCurrent(_ entry: String, of title: TitleID, part: SavePart, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO \(SavesTables.current) (holder, title, slot, entry) VALUES (?, ?, ?, ?)", arguments: [holder(of: part), title.rawValue, part.rawValue, entry])
    }

    func clearCurrent(of title: TitleID, part: SavePart, in db: Database) throws {
        try db.execute(sql: "DELETE FROM \(SavesTables.current) WHERE title = ? AND slot = ? AND holder = ?", arguments: [title.rawValue, part.rawValue, holder(of: part)])
    }

    func currentEntry(of title: TitleID, part: SavePart, in db: Database) throws -> String? {
        try String.fetchOne(db, sql: "SELECT entry FROM \(SavesTables.current) WHERE title = ? AND slot = ? AND holder = ?", arguments: [title.rawValue, part.rawValue, holder(of: part)])
    }

    func parts(in db: Database) throws -> [(TitleID, SavePart)] {
        try Row.fetchAll(db, sql: "SELECT DISTINCT title, slot, holder FROM \(SavesTables.lineage) ORDER BY title, slot").compactMap { row in
            guard let part = SavePart(rawValue: row["slot"]), holder(of: part) == row["holder"] else { return nil }
            return (TitleID(row["title"] as String), part)
        }
    }

    func snapshots(of title: TitleID, part: SavePart, in db: Database) throws -> [Row] {
        try Row.fetchAll(db, sql: "SELECT * FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ? AND holder = ? ORDER BY commitNumber, id", arguments: [title.rawValue, part.rawValue, holder(of: part)])
    }

    func addSnapshot(of title: TitleID, part: SavePart, kind: String, number: Int, gameBuild: String, digest: Digest, taken: Date, entry: String?, folder: String, in db: Database) throws {
        try db.execute(
            sql: "INSERT OR IGNORE INTO \(SavesTables.snapshot) (holder, title, slot, kind, commitNumber, gameBuild, digest, taken, entry, folder) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            arguments: [holder(of: part), title.rawValue, part.rawValue, kind, number, gameBuild, digest.rawValue, taken, entry, folder]
        )
    }

    /// A copy set aside as someone else's comes to whoever's history has it.
    func takeSetAside(of title: TitleID, in history: Set<Digest>, in db: Database) throws {
        let part = SavePart.device
        let found = try Row.fetchAll(
            db, sql: "SELECT id, holder, digest FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ? AND holder <> ? AND kind = ? AND entry IS NULL",
            arguments: [title.rawValue, part.rawValue, holder(of: part), SnapshotKind.replaced.rawValue]
        )
        for row in found {
            let digest = Digest(row["digest"] as String)
            guard history.contains(digest), try !SaveRows(holder: row["holder"]).entries(of: title, part: part, in: db).contains(where: { $0.digest == digest }) else { continue }
            try db.execute(sql: "UPDATE OR IGNORE \(SavesTables.snapshot) SET holder = ? WHERE id = ?", arguments: [holder(of: part), row["id"] as Int64])
        }
    }
}
