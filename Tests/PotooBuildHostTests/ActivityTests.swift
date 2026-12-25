import Foundation
import GRDB
import PotooBuildHost
import PotooInterface
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct ActivityTests {
    @Test func theOwnerSeesWhatRunsWhoAskedAndWhatIsStored() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let base = try await fixture.source("Puzzle Game [v0].nsp", "0100000000010000 base 0")
        fixture.engine.hold()
        try await fixture.host.receive(fixture.request(fixture.manifest(base: base)), from: "alice")
        try await eventually { fixture.engine.isHeld }
        let running = try #require(try await fixture.host.activity().jobs.first)
        #expect(running.state == .running)
        #expect(running.name == "Puzzle Game")
        #expect(running.platform == .iOS)
        #expect(running.askedBy == ["alice"])
        fixture.engine.release()
        await fixture.host.waitUntilIdle()
        let activity = try await fixture.host.activity()
        #expect(activity.jobs.map(\.state) == [.built])
        #expect(activity.jobs[0].steps.contains { $0.name == "compile" })
        let stored = try #require(activity.builds.first)
        #expect(stored.name == "Puzzle Game")
        #expect(stored.bytes > 0)
    }

    @Test func cancellingAQueuedJobTellsWhoeverWaits() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let first = try await fixture.source("one.nsp", "0100000000010000 base 0")
        let second = try await fixture.source("two.nsp", "0100000000020000 base 0")
        fixture.engine.hold()
        try await fixture.host.receive(fixture.request(fixture.manifest(base: first)), from: "alice")
        try await eventually { fixture.engine.isHeld }
        let waiting = fixture.request(fixture.manifest(base: second))
        try await fixture.host.receive(waiting, from: "bob")
        let queued = try #require(try await fixture.host.activity().jobs.first { $0.state == .queued })
        try await fixture.host.carryOut(.cancel(job: queued.id))
        let answer = try #require(fixture.transport.messages(BuildFinished.self).first { $0.request == waiting.id })
        guard case .failed(_, _, let reason) = answer.result else { Issue.record("not failed"); return }
        #expect(reason == .cancelled)
        fixture.engine.release()
        await fixture.host.waitUntilIdle()
        #expect(fixture.engine.builds.count == 1)
        #expect(try await fixture.host.activity().jobs.map(\.state).sorted { $0.rawValue < $1.rawValue } == [.built, .cancelled])
    }

    @Test func aFailedJobIsBuiltAgainForWhoeverAsksNext() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let base = try await fixture.source("game.nsp", "0100000000010000 base 0")
        let manifest = fixture.manifest(base: base)
        fixture.engine.failNext(at: "compile")
        try await fixture.host.receive(fixture.request(manifest), from: "alice")
        await fixture.host.waitUntilIdle()
        let failed = try #require(try await fixture.host.activity().jobs.first)
        #expect(failed.state == .failed)
        #expect(failed.failedStep == "compile")
        #expect(failed.logTail == ["boom"])
        try await fixture.host.carryOut(.buildAgain(job: failed.id))
        await fixture.host.waitUntilIdle()
        #expect(fixture.engine.builds.count == 2)
        let again = fixture.request(manifest, device: "tablet")
        try await fixture.host.receive(again, from: "bob")
        await fixture.host.waitUntilIdle()
        #expect(fixture.engine.builds.count == 2)
        guard case .built = try #require(fixture.transport.messages(BuildFinished.self).first { $0.request == again.id }).result else { Issue.record("not built"); return }
    }

    @Test func deletingABuildKeepsTheFilesAnotherBuildShares() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let base = try await fixture.source("game.nsp", "0100000000010000 base 0")
        let manifest = fixture.manifest(base: base)
        try await fixture.host.receive(fixture.request(manifest), from: "alice")
        await fixture.host.waitUntilIdle()
        fixture.engine.setToolchain("2")
        try await fixture.host.receive(fixture.request(manifest, device: "tablet"), from: "alice")
        await fixture.host.waitUntilIdle()
        let stored = try await fixture.host.activity()
        let builds = stored.builds.sorted { $0.finished < $1.finished }
        #expect(builds.count == 2)
        #expect(stored.storedBytes == builds[0].bytes)
        #expect(stored.engines.map(\.current) == ["abc1234"])
        #expect(builds.allSatisfy { $0.engine == BuildEngine(engine: "test-engine", commit: "abc1234") })
        let chunks = fixture.host.layout.chunks.folder
        let before = try FileManager.default.contentsOfDirectory(atPath: chunks.path).filter { !$0.hasPrefix(".") }.count
        #expect(before > 0)

        try await fixture.host.carryOut(.delete(build: builds[0].id))
        #expect(try await fixture.host.activity().builds.map(\.id) == [builds[1].id])
        let asked = fixture.request(manifest, device: "phone-2")
        try await fixture.host.receive(asked, from: "bob")
        await fixture.host.waitUntilIdle()
        #expect(fixture.engine.builds.count == 2)
        guard case .built = try #require(fixture.transport.messages(BuildFinished.self).first { $0.request == asked.id }).result else { Issue.record("not built"); return }

        try await fixture.host.carryOut(.delete(build: builds[1].id))
        #expect(try await fixture.host.activity().builds.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: chunks.path).filter { !$0.hasPrefix(".") }.isEmpty)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: fixture.host.layout.snapshots.path)) ?? []).isEmpty)
    }

    @Test(arguments: ["UPDATE build SET artifact = x'00' WHERE buildKey = ?", "UPDATE control SET covers = x'00' WHERE ? != ''"])
    func aBuildIsNotDeletedWhileWhatOthersNeedCantBeRead(damage: String) async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let manifest = fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0"))
        try await fixture.host.receive(fixture.request(manifest), from: "alice")
        await fixture.host.waitUntilIdle()
        fixture.engine.setToolchain("2")
        try await fixture.host.receive(fixture.request(manifest, device: "tablet"), from: "alice")
        await fixture.host.waitUntilIdle()
        let builds = try await fixture.host.activity().builds.sorted { $0.finished < $1.finished }
        let chunks = fixture.host.layout.chunks.folder.path
        let before = try FileManager.default.contentsOfDirectory(atPath: chunks).sorted()
        let damaged = try await DatabaseQueue(path: fixture.host.layout.database.path).write { db in
            try db.execute(sql: damage, arguments: [builds[1].id])
            return db.changesCount
        }
        #expect(damaged > 0)

        await #expect { try await fixture.host.carryOut(.delete(build: builds[0].id)) } throws: { ($0 as? Reason)?.code == Reason.unreadableData.code }
        #expect(try FileManager.default.contentsOfDirectory(atPath: chunks).sorted() == before)
        #expect(try await fixture.host.activity().builds.map(\.id).contains(builds[0].id))
    }

    @Test func aGameBuiltAheadIsReadyForTheDeviceThatAsksNext() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let base = try await fixture.source("Puzzle Game [v0].nsp", "0100000000010000 base 0")
        try await fixture.host.carryOut(.build(title: "0100000000010000", platform: .iOS))
        try await fixture.host.carryOut(.build(title: "0100000000010000", platform: .iOS))
        await fixture.host.waitUntilIdle()
        let built = try await fixture.host.activity()
        #expect(built.jobs.map(\.state) == [.built])
        #expect(built.jobs[0].askedBy.isEmpty)

        try await fixture.host.receive(fixture.request(fixture.manifest(base: base)), from: "alice")
        await fixture.host.waitUntilIdle()
        #expect(try await fixture.host.activity().jobs.count == 1)
        await #expect(throws: Reason.self) { try await fixture.host.carryOut(.build(title: "0100000000099999", platform: .iOS)) }
    }

    @Test(arguments: [true, false])
    func aRequestForABuildThatIsStoppingGetsAJobOfItsOwn(stoppedByTheOwner: Bool) async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let manifest = fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0"))
        fixture.engine.hold()
        let first = fixture.request(manifest, device: "phone"), second = fixture.request(manifest, device: "phone")
        try await fixture.host.receive(first, from: "alice")
        try await eventually { fixture.engine.isHeld }
        if stoppedByTheOwner {
            try await fixture.host.carryOut(.cancel(job: fixture.host.jobs()[0].id.rawValue))
        } else {
            try await fixture.host.cancel(first.id, from: "alice")
        }
        #expect(try await fixture.host.jobs().map(\.state) == ["cancelled"])
        try await fixture.host.receive(second, from: "alice")
        fixture.engine.release()
        await fixture.host.waitUntilIdle()
        #expect(try await fixture.host.jobs().map(\.state) == ["cancelled", "built"])
        let last = try #require(fixture.transport.messages(BuildFinished.self).last)
        #expect(last.request == second.id)
        guard case .built = last.result else { Issue.record("\(last.result)"); return }
    }
}
