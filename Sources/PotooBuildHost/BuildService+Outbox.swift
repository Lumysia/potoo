import Foundation
import GRDB
import PotooInterface
import PotooOutbox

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
    public func flush() async {
        await outbox.send { message in
            try await transport.deliver(kind: message.kind, payload: message.payload, files: try files(named: message), to: PersonRef(message.person))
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

    static func queue<Kind: DataKind>(_ message: Kind, to person: PersonRef, in db: Database) throws {
        try db.execute(sql: "INSERT INTO outbox (person, kind, payload) VALUES (?, ?, ?)", arguments: [person.rawValue, Kind.descriptor.name, try message.encoded()])
    }

    @discardableResult
    static func answerRequests(of job: BuildJobID, _ result: BuildFinished.Result, in db: Database) throws -> [AnsweredRequest] {
        try RequestRow.filter(Column("job") == job.rawValue && Column("state") == RequestState.waiting.rawValue).fetchAll(db).map { row in
            var request = row
            request.state = .answered
            if case .built(let artifact) = result { request.build = artifact.buildKey.rawValue }
            try request.update(db)
            let answered = AnsweredRequest(id: BuildRequestID(request.id), person: PersonRef(request.person), device: try Wire.decode(DeviceInfo.self, from: request.device))
            try queue(BuildFinished(request: answered.id, result: result), to: answered.person, in: db)
            return answered
        }
    }

    static func answerCancelled(_ job: BuildJobID, in db: Database) throws {
        try answerRequests(of: job, .failed(step: "queue", logTail: [], reason: .cancelled), in: db)
        try answerPipelineWaiters(of: job, in: db) { PipelineFailed(request: $0, reason: .cancelled) }
    }

    static func answerPipelineWaiters<Kind: DataKind>(of job: BuildJobID, in db: Database, _ message: (BuildRequestID) -> Kind) throws {
        for var waiter in try PipelineWaiterRow.filter(Column("job") == job.rawValue && Column("state") == RequestState.waiting.rawValue).fetchAll(db) {
            try queue(message(BuildRequestID(waiter.request)), to: PersonRef(waiter.person), in: db)
            waiter.state = .answered
            try waiter.update(db)
        }
    }
}

struct AnsweredRequest {
    var id: BuildRequestID
    var person: PersonRef
    var device: DeviceInfo
}
