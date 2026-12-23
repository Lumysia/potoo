import Foundation
import GRDB
import PotooInterface
import PotooOutbox

/// One message waiting to be handed to the transport.
struct HostMessage: OutboxItem {
    static let table = OutboxTable<HostMessage>("outbox", lane: "person")

    let id: Int64
    let person: String
    let kind: String
    let payload: Data

    var lane: String { person }

    init(row: Row) throws {
        id = row["id"]
        person = row["person"]
        kind = row["kind"]
        payload = row["payload"]
    }
}

extension BuildService {
    /// Hands every queued message to the transport, oldest first for each person; when one
    /// fails, that person's later messages wait with it and everyone else's still go.
    public func flush() async {
        await outbox.send { message in
            try await transport.deliver(kind: message.kind, payload: message.payload, files: try files(named: message), to: PersonID(message.person))
        }
    }

    private func files(named message: HostMessage) throws(Reason) -> [URL] {
        guard let kind = DataKinds.kind(named: message.kind) as? any FileCarrying.Type else { return [] }
        var urls: [URL] = []
        for file in try kind.decoded(from: message.payload, version: kind.descriptor.version).files {
            if let url = try storedFile(of: file) { urls.append(url) }
        }
        return urls
    }

    /// Queues `message` in the transaction that writes the fact it tells.
    static func queue<Kind: DataKind>(_ message: Kind, to person: PersonID, in db: Database) throws {
        try db.execute(sql: "INSERT INTO outbox (person, kind, payload) VALUES (?, ?, ?)", arguments: [person.rawValue, Kind.descriptor.name, try message.encoded()])
    }

    /// Tells everyone still waiting for `job` its result.
    @discardableResult
    static func answerRequests(of job: BuildJobID, _ result: BuildFinished.Result, in db: Database) throws -> [AnsweredRequest] {
        try RequestRow.filter(Column("job") == job.rawValue && Column("state") == RequestState.waiting.rawValue).fetchAll(db).map { row in
            var request = row
            request.state = .answered
            try request.update(db)
            let answered = AnsweredRequest(id: BuildRequestID(request.id), person: PersonID(request.person), device: try Wire.decode(DeviceInfo.self, from: request.device))
            try queue(BuildFinished(request: answered.id, result: result), to: answered.person, in: db)
            return answered
        }
    }

    /// Tells everyone still waiting for a cancelled job.
    static func answerCancelled(_ job: BuildJobID, in db: Database) throws {
        try answerRequests(of: job, .failed(step: "queue", logTail: [], reason: .cancelled), in: db)
        try answerPipelineWaiters(of: job, in: db) { PipelineFailed(request: $0, reason: .cancelled) }
    }

    /// Tells every device still waiting for the archive `job` makes how it ended.
    static func answerPipelineWaiters<Kind: DataKind>(of job: BuildJobID, in db: Database, _ message: (BuildRequestID) -> Kind) throws {
        for var waiter in try PipelineWaiterRow.filter(Column("job") == job.rawValue && Column("state") == RequestState.waiting.rawValue).fetchAll(db) {
            try queue(message(BuildRequestID(waiter.request)), to: PersonID(waiter.person), in: db)
            waiter.state = .answered
            try waiter.update(db)
        }
    }
}

struct AnsweredRequest {
    var id: BuildRequestID
    var person: PersonID
    var device: DeviceInfo
}
