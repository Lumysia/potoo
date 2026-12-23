import GRDB
import PotooInterface

/// Empties one outbox table, one item at a time however many callers ask at once, so an older
/// value never lands after a newer one and nothing is handed over twice.
public final class OutboxSender<Item: OutboxItem>: Sendable {
    private let table: OutboxTable<Item>
    private let database: any DatabaseWriter
    private let rounds = Rounds()
    private let log = Log("outbox")

    public init(_ table: OutboxTable<Item>, in database: any DatabaseWriter) {
        self.table = table
        self.database = database
    }

    /// Hands every waiting item to `deliver`, oldest first, and returns once each one queued
    /// before the call went or has to wait. An item that fails stays, with the rest of its lane,
    /// for the next call.
    public func send(_ deliver: (Item) async throws -> Void) async {
        await rounds.run {
            var held: Set<String> = []
            while let item = await next(besides: held) {
                do {
                    try await deliver(item)
                    try await database.write { [table] db in try table.remove(item, in: db) }
                } catch {
                    held.insert(item.lane)
                    log.problem("table=\(table.name) phase=send held=\(held.count) reason=\(Reason(error).code)")
                }
            }
        }
    }

    private func next(besides held: Set<String>) async -> Item? {
        do {
            return try await database.read { [table] db in try table.next(besides: held, in: db) }
        } catch {
            log.problem("table=\(table.name) phase=read reason=\(Reason(error).code)")
            return nil
        }
    }
}
