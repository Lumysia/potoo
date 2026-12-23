import GRDB
import PotooInterface
import PotooOutbox
import Synchronization
import Testing

private struct Letter: OutboxItem {
    let id: Int64
    let lane: String
    let text: String

    init(row: Row) throws {
        id = row["id"]
        lane = row["person"]
        text = row["text"]
    }
}

private struct Post {
    let database: DatabaseQueue
    let sender: OutboxSender<Letter>
    let delivered = Delivered()

    init() throws {
        database = try DatabaseQueue()
        try database.write { db in
            try db.create(table: "letters") { table in
                table.autoIncrementedPrimaryKey("id")
                table.column("person", .text).notNull()
                table.column("text", .text).notNull()
            }
        }
        sender = OutboxSender(OutboxTable("letters", lane: "person"), in: database)
    }

    func queue(_ text: String, to person: String) async throws {
        try await database.write { db in try db.execute(sql: "INSERT INTO letters (person, text) VALUES (?, ?)", arguments: [person, text]) }
    }

    var waiting: [String] {
        get async throws { try await database.read { db in try String.fetchAll(db, sql: "SELECT text FROM letters ORDER BY id") } }
    }
}

private final class Delivered: Sendable {
    private let state = Mutex<[String]>([])
    var texts: [String] { state.withLock { $0 } }
    func add(_ text: String) { state.withLock { $0.append(text) } }
}

@Suite struct OutboxSenderTests {
    @Test func manySendersHandEachItemOverOnceAndInOrder() async throws {
        let post = try Post()
        await withThrowingTaskGroup { group in
            for number in 0 ..< 40 {
                group.addTask {
                    try await post.queue("\(number)", to: "ada")
                    await post.sender.send { letter in
                        await Task.yield()
                        post.delivered.add("\(letter.id)")
                    }
                }
            }
        }
        #expect(post.delivered.texts == (1 ... 40).map(String.init))
        #expect(try await post.waiting.isEmpty)
    }

    @Test func aFailureHoldsBackOnlyItsOwnLane() async throws {
        let post = try Post()
        try await post.queue("a1", to: "ada")
        try await post.queue("b1", to: "ben")
        try await post.queue("a2", to: "ada")
        try await post.queue("b2", to: "ben")
        await post.sender.send { letter in
            guard letter.lane != "ada" else { throw Reason.offline }
            post.delivered.add(letter.text)
        }
        #expect(post.delivered.texts == ["b1", "b2"])
        #expect(try await post.waiting == ["a1", "a2"])
        await post.sender.send { letter in post.delivered.add(letter.text) }
        #expect(post.delivered.texts == ["b1", "b2", "a1", "a2"])
    }

    @Test(arguments: [Reason.malformed, .tooLarge, .unsupported])
    func whatCanNeverGoIsDroppedAndTheRestGoes(_ reason: Reason) async throws {
        let post = try Post()
        try await post.queue("broken", to: "ada")
        try await post.queue("fine", to: "ada")
        await post.sender.send { letter in
            guard letter.text != "broken" else { throw reason }
            post.delivered.add(letter.text)
        }
        #expect(post.delivered.texts == ["fine"])
        #expect(try await post.waiting.isEmpty)
    }

    @Test func aCancelledCallerStillRemovesWhatItHandedOver() async throws {
        let post = try Post()
        try await post.queue("a1", to: "ada")
        await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await post.sender.send { letter in post.delivered.add(letter.text) }
        }.value
        await post.sender.send { letter in post.delivered.add(letter.text) }
        #expect(post.delivered.texts == ["a1"])
    }
}
