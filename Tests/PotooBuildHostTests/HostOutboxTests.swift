import Foundation
import GRDB
@testable import PotooBuildHost
import PotooInterface
import PotooTestSupport
import Testing

@Suite struct HostOutboxTests {
    @Test func messagesAnOlderHostStillHadToSendGoInTheirOrder() throws {
        let queue = try DatabaseQueue()
        try HostDatabase.migrator.migrate(queue, upTo: "buildhost.names")
        try queue.write { db in
            for (id, kind, minute, handedOver) in [("c", "first", 1, false), ("b", "sent", 2, true), ("a", "second", 3, false)] {
                try db.execute(sql: "INSERT INTO outbox (id, person, kind, payload, createdAt, handedOver) VALUES (?, 'alice', ?, x'00', ?, ?)", arguments: [id, kind, Date(timeIntervalSince1970: Double(minute * 60)), handedOver])
            }
        }
        try HostDatabase.migrator.migrate(queue)
        #expect(try queue.read { db in try HostMessage.fetchAll(db, sql: "SELECT * FROM outbox ORDER BY id") }.map(\.kind) == ["first", "second"])
    }

    @Test func aRefusedRequestIsAnsweredOnce() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let request = fixture.request(fixture.manifest(base: "base"))
        try await fixture.host.refuse(request, from: "alice", because: .notFound)
        try await fixture.host.refuse(request, from: "alice", because: .notFound)
        try await fixture.host.receive(request, from: "alice")
        #expect(fixture.transport.messages(BuildFinished.self).map(\.result) == [.failed(step: "receive", logTail: [], reason: .notFound)])
        #expect(try await fixture.host.jobs().isEmpty)
    }

    @Test func aBuildThatCantTellEveryoneStaysOpen() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.hold()
        try await fixture.host.receive(fixture.request(fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0"))), from: "alice")
        try await eventually { fixture.engine.isHeld }
        try await fixture.host.database.write { db in
            try db.execute(sql: "CREATE TRIGGER full BEFORE INSERT ON outbox BEGIN SELECT RAISE(ABORT, 'full'); END")
        }
        fixture.engine.release()
        await fixture.host.waitUntilIdle()
        #expect(try await fixture.host.jobs().map(\.state) == ["running"])
        try await fixture.host.database.write { db in try db.execute(sql: "DROP TRIGGER full") }
        try await fixture.host.resume()
        await fixture.host.waitUntilIdle()
        #expect(try await fixture.host.jobs().map(\.state) == ["built"])
        #expect(fixture.transport.messages(BuildFinished.self).count == 1)
    }
}
