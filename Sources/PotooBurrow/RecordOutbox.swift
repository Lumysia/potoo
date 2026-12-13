import BurrowCore
import Foundation
import GRDB
import PotooInterface

/// A module's queue of personal-record writes waiting for Burrow. The module enqueues a write in
/// the same transaction as its local fact; `pump` hands the queue to Burrow in order and drops
/// each row once Burrow took it. Works without Burrow: rows wait until there is one.
public struct RecordOutbox: Sendable {
    public let table: String
    private let kinds: [String: KindHandler]

    /// `module` prefixes the table, so each module keeps to its own tables; `kinds` are the
    /// record kinds the module writes.
    public init(module: String, kinds: [any RecordKind.Type]) {
        table = "\(module)_outbox"
        self.kinds = Dictionary(uniqueKeysWithValues: kinds.map { ($0.descriptor.name, KindHandler($0)) })
    }

    /// Creates the table; call it from the module's own migration.
    public func create(in db: Database) throws {
        try db.create(table: table) { table in
            table.autoIncrementedPrimaryKey("id")
            table.column("kind", .text).notNull()
            table.column("key", .text).notNull()
            table.column("operation", .text).notNull()
            table.column("payload", .blob).notNull()
        }
    }

    /// Queues `record` as the latest value of its key, or as an element added to its set.
    public func write<Kind: RecordKind>(_ record: Kind, in db: Database) throws {
        try enqueue(record, .write, in: db)
    }

    /// Queues the removal of `record` from an add-remove set.
    public func remove<Kind: RecordKind>(_ record: Kind, in db: Database) throws {
        guard case .record(.addRemoveSet, _) = Kind.descriptor.category else { throw Reason.unsupported }
        try enqueue(record, .remove, in: db)
    }

    /// Keys of `kind` with writes Burrow hasn't taken yet. Values Burrow reports for these keys
    /// are older than the local fact and must not replace it.
    public func pendingKeys<Kind: RecordKind>(of kind: Kind.Type, in db: Database) throws -> Set<String> {
        Set(try String.fetchAll(db, sql: "SELECT key FROM \(table) WHERE kind = ?", arguments: [Kind.descriptor.name]))
    }

    /// Hands every queued write to Burrow, oldest first.
    public func pump(_ database: any DatabaseWriter, to data: AppData) async throws(Reason) {
        while let row = try await next(database) {
            guard let handler = kinds[row.kind] else { throw Reason.unsupported }
            try await handler.apply(row.operation, row.payload, data)
            do {
                try await database.write { db in try db.execute(sql: "DELETE FROM \(table) WHERE id = ?", arguments: [row.id]) }
            } catch {
                throw Reason(error)
            }
        }
    }

    public func isEmpty(in db: Database) throws -> Bool {
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table)") == 0
    }

    private func next(_ database: any DatabaseWriter) async throws(Reason) -> (id: Int64, kind: String, operation: Operation, payload: Data)? {
        do {
            return try await database.read { db in
                guard let row = try Row.fetchOne(db, sql: "SELECT id, kind, operation, payload FROM \(table) ORDER BY id LIMIT 1") else { return nil }
                guard let operation = Operation(rawValue: row["operation"]) else { throw Reason.malformed }
                return (row["id"], row["kind"], operation, row["payload"])
            }
        } catch {
            throw Reason(error)
        }
    }

    private func enqueue<Kind: RecordKind>(_ record: Kind, _ operation: Operation, in db: Database) throws {
        guard kinds[Kind.descriptor.name] != nil else { throw Reason.unsupported }
        try db.execute(
            sql: "INSERT INTO \(table) (kind, key, operation, payload) VALUES (?, ?, ?, ?)",
            arguments: [Kind.descriptor.name, record.recordKey, operation.rawValue, try Wire.encode(record)]
        )
    }
}

enum Operation: String, Sendable {
    case write
    case remove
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
                throw Reason(error)
            } catch let error as Reason {
                throw error
            } catch {
                throw Reason(error)
            }
        }
    }
}
