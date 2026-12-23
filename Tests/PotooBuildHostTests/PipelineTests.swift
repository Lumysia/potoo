import Foundation
import PotooBuildHost
import PotooInterface
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct PipelineTests {
    @Test func eachArchitectureGetsOneArchiveAfterTheBuild() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.makePipelines()
        let manifest = fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0"))
        let phone = fixture.request(manifest, device: "phone", architecture: "applegpu_g17p")
        let tablet = fixture.request(manifest, device: "tablet", architecture: "applegpu_g17p")
        let mac = fixture.request(manifest, device: "mac", architecture: "applegpu_g16s")
        try await fixture.host.receive(phone, from: "alice")
        await fixture.host.waitUntilIdle()
        try await fixture.host.receive(tablet, from: "alice")
        try await fixture.host.receive(mac, from: "alice")
        await fixture.host.waitUntilIdle()

        #expect(fixture.engine.builds.count == 1)
        #expect(fixture.engine.pipelinesStarted == ["applegpu_g17p", "applegpu_g16s"])
        let ready = fixture.transport.messages(PipelineReady.self)
        #expect(Set(ready.map(\.request)) == [phone.id, tablet.id, mac.id])
        #expect(ready.first { $0.request == mac.id }?.chunk.variant == "applegpu_g16s")
        #expect(ready.first { $0.request == phone.id }?.chunk == ready.first { $0.request == tablet.id }?.chunk)
        let kinds = fixture.transport.deliveries.filter { $0.person == "alice" }.map(\.kind)
        #expect(kinds.firstIndex(of: PipelineReady.descriptor.name)! > kinds.firstIndex(of: BuildFinished.descriptor.name)!)
    }

    @Test func aHostWithArchivesOffMakesNoneAndQueuesNothing() async throws {
        let fixture = try HostFixture(pipelineArchives: false)
        defer { fixture.cleanUp() }
        fixture.engine.makePipelines()
        let request = fixture.request(fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0")))
        try await fixture.host.receive(request, from: "alice")
        await fixture.host.waitUntilIdle()

        #expect(fixture.transport.messages(BuildFinished.self).map(\.request) == [request.id])
        #expect(fixture.engine.pipelinesStarted.isEmpty)
        #expect(fixture.transport.messages(PipelineReady.self).isEmpty)
        #expect(fixture.transport.messages(PipelineFailed.self).isEmpty)
        #expect(try await fixture.host.jobs().map(\.state) == ["built"])
    }

    @Test func archivesAnEarlierRunQueuedAreCancelledWhenThisRunMakesNone() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.makePipelines()
        fixture.engine.holdPipelines()
        let request = fixture.request(fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0")))
        try await fixture.host.receive(request, from: "alice")
        try await eventually { fixture.engine.isPipelineHeld }
        await fixture.host.stop()
        #expect(try await fixture.host.jobs().map(\.state) == ["built", "queued"])

        let restarted = try BuildService(layout: HostLayout(root: fixture.root), engine: fixture.engine, transport: fixture.transport, offer: HostOffer(engine: "test-engine", engineCommit: "abc1234", targets: []), pipelineArchives: false)
        try await restarted.resume()
        await restarted.waitUntilIdle()

        #expect(try await restarted.jobs().map(\.state) == ["built", "cancelled"])
        let failed = try #require(fixture.transport.messages(PipelineFailed.self).first)
        #expect(failed.request == request.id)
        #expect(failed.reason == .cancelled)
        #expect(fixture.engine.pipelinesStarted.count == 1)
        #expect(try await restarted.activity().jobs.filter { $0.state == .queued }.isEmpty)
        #expect(fixture.transport.statuses.last?.queued == 0)
    }

    @Test func aBuildRunsBeforeAnArchiveAndTheArchiveResumes() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.makePipelines()
        fixture.engine.holdPipelines()
        try await fixture.host.receive(fixture.request(fixture.manifest(base: try await fixture.source("first.nsp", "0100000000010000 base 0 first"))), from: "alice")
        try await eventually { fixture.engine.isPipelineHeld }
        let second = fixture.request(fixture.manifest(base: try await fixture.source("second.nsp", "0100000000010000 base 0 second")))
        try await fixture.host.receive(second, from: "bob")
        try await eventually { fixture.transport.messages(BuildFinished.self).contains { $0.request == second.id } }
        #expect(fixture.engine.builds.count == 2)
        await fixture.host.waitUntilIdle()
        #expect(fixture.transport.messages(PipelineReady.self).count == 2)
        #expect(fixture.engine.pipelinesStarted.count == 3)
    }

    @Test func anArchiveMakesWayForAGameAndResumes() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.makePipelines()
        fixture.engine.holdPipelines()
        try await fixture.host.receive(fixture.request(fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0"))), from: "alice")
        try await eventually { fixture.engine.isPipelineHeld }
        await fixture.host.pause(for: .hostPlaying)
        await fixture.host.waitUntilIdle()
        #expect(try await fixture.host.jobs().map(\.state) == ["built", "queued"])
        #expect(fixture.transport.messages(PipelineFailed.self).isEmpty)

        await fixture.host.pause(for: nil)
        await fixture.host.waitUntilIdle()
        #expect(fixture.transport.messages(PipelineReady.self).count == 1)
        #expect(fixture.engine.pipelineWorkFound == [false, true])
    }

    @Test func anEngineUpdateMakesTheArchiveAgainFromTheKeptWork() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.makePipelines()
        let base = try await fixture.source("game.nsp", "0100000000010000 base 0")
        try await fixture.host.receive(fixture.request(fixture.manifest(base: base)), from: "alice")
        await fixture.host.waitUntilIdle()
        try await fixture.host.receive(fixture.request(fixture.manifest(base: base, engineCommit: "def5678")), from: "alice")
        await fixture.host.waitUntilIdle()

        #expect(fixture.engine.builds.count == 2)
        #expect(fixture.engine.pipelinesStarted == ["applegpu_g17p", "applegpu_g17p"])
        #expect(fixture.engine.pipelineWorkFound == [false, true])
        #expect(fixture.transport.messages(PipelineReady.self).count == 2)
    }

    @Test func aFailedArchiveTellsEveryoneWaiting() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.makePipelines()
        fixture.engine.failPipelines()
        let request = fixture.request(fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0")))
        try await fixture.host.receive(request, from: "alice")
        await fixture.host.waitUntilIdle()
        let failed = try #require(fixture.transport.messages(PipelineFailed.self).first)
        #expect(failed.request == request.id)
        #expect(failed.reason == .buildFailed)
        #expect(fixture.transport.messages(BuildFinished.self).count == 1)
        let job = try #require(try await fixture.host.jobs().first { $0.state == "failed" })
        #expect(job.failure?.step == "pipelines")
        #expect(job.failure?.logTail == ["metal-tt failed"])

        let again = fixture.request(request.manifest, device: "tablet")
        try await fixture.host.receive(again, from: "alice")
        await fixture.host.waitUntilIdle()
        #expect(fixture.transport.messages(PipelineReady.self).map(\.request) == [again.id])
        let retry = try #require(try await fixture.host.jobs().last)
        #expect(retry.clonedFrom == "an earlier attempt")
    }
}
