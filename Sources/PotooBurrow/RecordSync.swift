import BurrowCore
import GRDB
import PotooInterface
import PotooOutbox
import Synchronization

public final class RecordSync: Sendable {
    private let outbox: RecordOutbox
    private let database: any DatabaseWriter
    private let sender: OutboxSender<QueuedRecord>
    private let receiving = Rounds()
    private let data = Mutex<AppData?>(nil)
    private let log = Log("records")

    public init(_ outbox: RecordOutbox, in database: any DatabaseWriter) {
        self.outbox = outbox
        self.database = database
        sender = OutboxSender(outbox.queue, in: database)
    }

    public func connect(_ data: AppData) {
        self.data.withLock { $0 = data }
    }

    public func disconnect() {
        data.withLock { $0 = nil }
    }

    public func send() async {
        guard let data = data.withLock({ $0 }) else { return }
        await sender.send { record in try await self.outbox.apply(record, to: data) }
    }

    public func receive<Values>(_ read: (AppData) async throws -> Values, adopt: (Values, RecordOutbox.Fence) async throws -> Void) async {
        guard let data = data.withLock({ $0 }) else { return }
        await receiving.run {
            do {
                let fence = try await database.read { [outbox] db in try outbox.fence(in: db) }
                try await adopt(try await read(data), fence)
            } catch {
                log.problem("table=\(outbox.table) phase=receive reason=\(Reason(error).code)")
            }
        }
    }
}
