import Foundation
import PotooFakes
@testable import PotooInstall
import PotooInterface
import PotooTestSupport
import Testing

struct ArchiveAndCacheTests {
    @Test("a pipeline archive arriving after the build joins the installed build without a switch")
    func archiveJoinsTheBuild() async throws {
        let rig = try await Rig.make()
        let build = try await rig.install()
        try await eventually { await rig.archive(of: build) != nil }
        let archive = try #require(await rig.archive(of: build))
        try await eventually { await rig.state().current?.files[archive.digest] != nil }
        let current = try #require(await rig.state().current)
        #expect(current.request == build.request && current.files.values.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        #expect(current.joined == [archive])
        try await eventually { await rig.world.messages(HeldChunks.self, for: rig.host.id).last?.content.chunks.contains(archive.digest) == true }
        #expect(await rig.state().awaitingFirstLaunch)
        await rig.finish()
    }

    @Test("only a pipeline archive joins a build that is already installed")
    func nothingElseArrivesAsAnArchive() async throws {
        let rig = try await Rig.make()
        await rig.host.failPipelines(.notEnoughSpace)
        let build = try await rig.install()
        let late = Data("late".utf8)
        for role in [ChunkRole.code, .shaderLibrary, .gameData] {
            await rig.installer.archiveArrived(Chunk(role: role, digest: await rig.world.put(late), size: Int64(late.count)), for: build.request)
            await rig.joinArchives()
        }
        #expect(await rig.state().current?.files.count == build.files.count)
        await rig.installer.archiveArrived(Chunk(role: .pipelines, digest: await rig.world.put(late), size: Int64(late.count)), for: build.request)
        try await eventually { await rig.state().current?.files.count == build.files.count + 1 }
        await rig.finish()
    }

    @Test("an archive for a build a session runs is laid out only once the session ended")
    func archiveWaitsForTheSession() async throws {
        let rig = try await Rig.make()
        await rig.client.gate.trap(.pipeline)
        let build = try await rig.install()
        let session = try await rig.engine.start(SessionPlan(build: build, saves: .localOnly))
        let marker = build.folder.appending(path: "placed")
        let placedAt = try FileManager.default.attributesOfItem(atPath: marker.path)[.creationDate] as? Date
        await rig.client.gate.release(.pipeline)
        let archive = try #require(await rig.archive(of: build))
        await rig.installer.archiveArrived(archive, for: build.request)
        #expect(await rig.state().current?.files.count == build.files.count)
        #expect(try FileManager.default.attributesOfItem(atPath: marker.path)[.creationDate] as? Date == placedAt)

        await (session as? FakeEngineSession)?.end(.exited)
        let reopened = try await rig.reopened()
        try await eventually { await reopened.state(of: rig.title).current?.files.count == build.files.count + 1 }
        #expect(await reopened.launchAvailability(of: rig.title) == .available)
        #expect(try FileManager.default.attributesOfItem(atPath: marker.path)[.creationDate] as? Date != placedAt)
        await rig.finish()
    }

    @Test("a session that starts while its build's archive downloads keeps the layout it runs from")
    func archiveFetchedMeanwhileWaits() async throws {
        let rig = try await Rig.make()
        await rig.client.gate.trap(.pipeline)
        let build = try await rig.install()
        let placements = await rig.engine.placements[build.request]
        let folder = await rig.installer.folder
        await rig.client.gate.trap(.fetch)
        await rig.client.gate.release(.pipeline)
        try await eventually { await rig.client.gate.isHolding(.fetch) }
        let session = try await rig.engine.start(SessionPlan(build: build, saves: .localOnly))
        await rig.client.gate.release(.fetch)
        await rig.joinArchives()
        #expect(await rig.state().current?.files.count == build.files.count)
        #expect(FileManager.default.fileExists(atPath: build.folder.appending(path: "placed").path))
        #expect(!FileManager.default.fileExists(atPath: folder.placing(build.request).path))

        await (session as? FakeEngineSession)?.end(.exited)
        await rig.joinArchives()
        #expect(await rig.state().current?.files.count == build.files.count + 1)
        #expect(await rig.engine.placements[build.request] != placements)
        await rig.finish()
    }

    @Test("stopping waits for the archive that joins, and it joins at the next start")
    func stoppingEndsTheJoin() async throws {
        let rig = try await Rig.make()
        await rig.client.gate.trap(.pipeline)
        let build = try await rig.install()
        await rig.client.gate.trap(.fetch)
        await rig.client.gate.release(.pipeline)
        try await eventually { await rig.client.gate.isHolding(.fetch) }
        #expect(await rig.installer.requestsUnderWay() == [build.request])
        let stopping = Task {
            await rig.installer.stop()
            return await rig.installer.requestsUnderWay()
        }
        let store = await rig.installer.chunks
        try await eventually { await store.transfers.values.allSatisfy(\.isCancelled) }
        await rig.client.gate.release(.fetch)
        #expect(await stopping.value.isEmpty)
        #expect(await rig.state().current?.files.count == build.files.count)

        let reopened = try await rig.reopened(client: rig.client)
        try await eventually { await reopened.state(of: rig.title).current?.files.count == build.files.count + 1 }
        await rig.finish()
    }

    @Test("an archive replayed after a restart doesn't lay out again the build it already joined")
    func replayedArchiveKeepsTheBuild() async throws {
        let rig = try await Rig.make()
        let build = try await rig.joined(try await rig.install())
        let archive = try #require(await rig.archive(of: build))
        let marker = build.folder.appending(path: "placed")
        let placedAt = try FileManager.default.attributesOfItem(atPath: marker.path)[.creationDate] as? Date
        let reopened = try await rig.reopened(client: rig.client)
        await reopened.archiveArrived(archive, for: build.request)
        #expect(await reopened.state(of: rig.title).current?.files.count == build.files.count)
        #expect(try FileManager.default.attributesOfItem(atPath: marker.path)[.creationDate] as? Date == placedAt)
        await rig.finish()
    }

    @Test("the engine's cache for a game is offered as space and cleared on request")
    func cacheIsReclaimable() async throws {
        let rig = try await Rig.make()
        try await rig.install()
        await rig.engine.setCacheBytes(9_000, of: rig.title)
        let offer = try #require(await rig.installer.reclaimable().first { $0.kind == .cache })
        #expect(offer.bytes == 9_000 && offer.builds.isEmpty)
        try await rig.installer.reclaim(offer)
        #expect(await rig.engine.cacheBytes(of: rig.title) == 0)
        #expect(await rig.state().current != nil)
        await rig.finish()
    }

    @Test("deleting a game clears its cache, once no session runs it")
    func deleteClearsTheCache() async throws {
        let rig = try await Rig.make()
        let build = try await rig.install()
        await rig.engine.setCacheBytes(9_000, of: rig.title)
        let session = try await rig.engine.start(SessionPlan(build: build, saves: .localOnly))
        try await rig.installer.delete(rig.title)
        #expect(await rig.engine.cacheBytes(of: rig.title) == 9_000)

        await (session as? FakeEngineSession)?.end(.exited)
        _ = try await rig.reopened()
        #expect(await rig.engine.cacheBytes(of: rig.title) == 0)
        await rig.finish()
    }
}

extension Rig {
    func archive(of build: InstalledBuild) async -> Chunk? {
        await world.messages(PipelineReady.self, for: Rig.person).first { $0.content.request == build.request }?.content.chunk
    }

    func joinArchives() async {
        await installer.joinArchives()
        for join in await installer.joins.values { await join.value }
    }

    func joined(_ build: InstalledBuild) async throws -> InstalledBuild {
        try await eventually {
            guard let archive = await archive(of: build) else { return false }
            return await state().current?.files[archive.digest] != nil
        }
        return try #require(await state().current)
    }
}
