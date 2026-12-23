import BurrowCore
import Foundation
import GRDB
import PotooInterface
import PotooOutbox

/// Burrow's change streams are only nudges: a snapshot they carry can predate a local write Burrow
/// has already taken. So take a `Fence`, read Burrow's current values, then adopt a key only if
/// `mayAdopt` allows it.
public struct RecordOutbox: Sendable {
    public let table: String
    private var marks: String { "\(table)_marks" }
    private let kinds: [String: KindHandler]

    public init(module: String, kinds: [any RecordKind.Type]) {
        table = "\(module)_outbox"
        self.kinds = Dictionary(uniqueKeysWithValues: kinds.map { ($0.descriptor.name, KindHandler($0)) })
    }

    public func create(in db: Database) throws {
        try db.create(table: table) { table in
            table.autoIncrementedPrimaryKey("id")
            table.column("kind", .text).notNull()
            table.column("key", .text).notNull()
            table.column("operation", .text).notNull()
            table.column("payload", .blob).notNull()
        }
        try db.create(table: marks) { table in
            table.column("kind", .text).notNull()
            table.column("key", .text).notNull()
            table.column("mark", .integer).notNull()
            table.primaryKey(["kind", "key"])
        }
    }

    public func write<Kind: RecordKind>(_ record: Kind, in db: Database) throws {
        try enqueue(record, .write, in: db)
    }

    public func remove<Kind: RecordKind>(_ record: Kind, in db: Database) throws {
        guard case .record(.addRemoveSet, _) = Kind.descriptor.category else { throw Reason.unsupported }
        try enqueue(record, .remove, in: db)
    }

    public struct Fence: Sendable {
        fileprivate let marks: [String: Int64]
        fileprivate let pending: Set<String>
    }

    public func fence(in db: Database) throws -> Fence {
        let marks = try Row.fetchAll(db, sql: "SELECT kind, key, mark FROM \(self.marks)").map { row in (Self.slot(row["kind"], row["key"]), row["mark"] as Int64) }
        let pending = try Row.fetchAll(db, sql: "SELECT kind, key FROM \(table)").map { row in Self.slot(row["kind"], row["key"]) }
        return Fence(marks: Dictionary(marks, uniquingKeysWith: max), pending: Set(pending))
    }

    public func mayAdopt<Kind: RecordKind>(_ kind: Kind.Type, key: String, since fence: Fence, in db: Database) throws -> Bool {
        let slot = Self.slot(Kind.descriptor.name, key)
        guard !fence.pending.contains(slot) else { return false }
        let mark = try Int64.fetchOne(db, sql: "SELECT mark FROM \(marks) WHERE kind = ? AND key = ?", arguments: [Kind.descriptor.name, key])
        return mark == fence.marks[slot]
    }

    private static func slot(_ kind: String, _ key: String) -> String {
        "\(kind)\u{0}\(key)"
    }

    var queue: OutboxTable<QueuedRecord> { OutboxTable(table) }

    func apply(_ record: QueuedRecord, to data: AppData) async throws(Reason) {
        guard let handler = kinds[record.kind] else { throw .unsupported }
        try await handler.apply(record.operation, record.payload, data)
    }

    public func isEmpty(in db: Database) throws -> Bool {
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table)") == 0
    }

    private func enqueue<Kind: RecordKind>(_ record: Kind, _ operation: Operation, in db: Database) throws {
        guard kinds[Kind.descriptor.name] != nil else { throw Reason.unsupported }
        try db.execute(
            sql: "INSERT INTO \(table) (kind, key, operation, payload) VALUES (?, ?, ?, ?)",
            arguments: [Kind.descriptor.name, record.recordKey, operation.rawValue, try Wire.encode(record)]
        )
        try db.execute(
            sql: "INSERT OR REPLACE INTO \(marks) (kind, key, mark) VALUES (?, ?, ?)",
            arguments: [Kind.descriptor.name, record.recordKey, db.lastInsertedRowID]
        )
    }
}

enum Operation: String, Sendable {
    case write
    case remove
}

struct QueuedRecord: OutboxItem {
    let id: Int64
    let kind: String
    let operation: Operation
    let payload: Data
    let lane = ""

    init(row: Row) throws {
        id = row["id"]
        kind = row["kind"]
        guard let operation = Operation(rawValue: row["operation"]) else { throw Reason.malformed }
        self.operation = operation
        payload = row["payload"]
    }
}

private struct KindHandler: Sendable {
    let apply: @Sendable (Operation, Data, AppData) async throws(Reason) -> Void

    init<Kind: RecordKind>(_ kind: Kind.Type) {
        apply = { operation, payload, data throws(Reason) in
            let record = try Wire.decode(Kind.self, from: payload)
            do {
                switch (Kind.descriptor.category, operation) {
                case (.record(.latestPerKey, _), .write):
                    try await data.set(record, for: record.recordKey, in: LatestRecords<String, Kind>(Kind.self))
                case (.record(.addRemoveSet, _), .write):
                    try await data.insert(record, into: RecordSet<Kind>(Kind.self))
                case (.record(.addRemoveSet, _), .remove):
                    try await data.remove(record, from: RecordSet<Kind>(Kind.self))
                case (.record(.growOnlySet, _), .write):
                    try await data.insert(record, into: GrowingSet<Kind>(Kind.self))
                case (.record(.perDevice, _), .write):
                    try await data.set(record, in: PerDeviceRecords<Kind>(Kind.self))
                default:
                    throw Reason.unsupported
                }
            } catch let error as BurrowError {
                throw Reason(burrow: error)
            } catch let error as Reason {
                throw error
            } catch {
                throw Reason(error)
            }
        }
    }
}
