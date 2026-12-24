import Foundation
import PotooFakes
@testable import PotooInstall
import PotooInterface
import PotooTestSupport
import Testing

struct RepairTests {
    @Test("a repair that fails offline keeps the fallback and its request, and completes once back online")
    func repairOffline() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        let second = try await rig.choose(Rig.choice(update: Rig.game.versions[1].update))
        let shared = Set(second.files.keys)
        for (digest, url) in first.files where !shared.contains(digest) {
            try FileManager.default.removeItem(at: url)
        }

        await rig.client.setOffline(true)
        let reopened = try await rig.reopened(client: rig.client)
        try await eventually { if case .failed(.offline) = await reopened.state(of: rig.title).preparation { true } else { false } }
        #expect(await reopened.state(of: rig.title).fallback?.request == first.request)

        await rig.client.setOffline(false)
        await reopened.firstLaunchEnded(rig.title, request: second.request, playable: false)
        try await eventually { await reopened.state(of: rig.title).current?.request == first.request }
        try await eventually { await reopened.launchAvailability(of: rig.title) == .available }
        try await eventually { await reopened.state(of: rig.title).preparation == .failed(.firstLaunchFailed) }
        await rig.finish()
    }

    @Test("a repair that wouldn't fit is refused before fetching anything")
    func repairChecksSpace() async throws {
        let rig = try await Rig.make()
        let build = try await rig.joined(try await rig.install())
        for url in build.files.values {
            try FileManager.default.removeItem(at: url)
        }
        rig.storage.setAvailableBytes(0)
        let fetched = await rig.client.fetched.count
        let reopened = try await rig.reopened(client: rig.client)
        try await eventually {
            if case .failed(let reason) = await reopened.state(of: rig.title).preparation { reason.code == Reason.notEnoughSpace.code } else { false }
        }
        #expect(await rig.client.fetched.count == fetched)
        #expect(await reopened.state(of: rig.title).current?.request == build.request)
        await rig.finish()
    }

    @Test("verify lays a damaged layout out again")
    func verifyReplaces() async throws {
        let rig = try await Rig.make()
        let build = try await rig.install()
        let marker = build.folder.appending(path: "placed")
        try FileManager.default.removeItem(at: marker)
        try await rig.installer.verify(rig.title)
        #expect(FileManager.default.fileExists(atPath: marker.path))
        await rig.finish()
    }

    @Test("verifies running at once while the archive joins each lay the build out whole")
    func concurrentVerifies() async throws {
        let rig = try await Rig.make()
        let build = try await rig.install()
        let marker = build.folder.appending(path: "placed")
        try? FileManager.default.removeItem(at: marker)
        try await withThrowingTaskGroup { group in
            for _ in 0..<8 {
                group.addTask { try await rig.installer.verify(rig.title) }
            }
            try await group.waitForAll()
        }
        _ = try await rig.joined(build)
        #expect(FileManager.default.fileExists(atPath: marker.path))
        #expect(await rig.state().current?.files.values.allSatisfy { FileManager.default.fileExists(atPath: $0.path) } == true)
        await rig.finish()
    }

    @Test("a manual rollback tells the host which chunks stay")
    func rollbackReportsHeld() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        _ = try await rig.choose(Rig.choice(update: Rig.game.versions[1].update))
        try await rig.installer.rollBack(rig.title)
        try await eventually { await rig.world.messages(HeldChunks.self, for: rig.host.id).last?.content.chunks == rig.state().current?.files.keys.sorted() }
        await rig.finish()
    }

    @Test("a second copy of a verified chunk never removes the first")
    func keepTwice() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "potoo-keep-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = InstallFolder(root: root)
        let digest: Digest = "fake:same"
        for _ in 0..<2 {
            try Data("bytes".utf8).write(to: folder.startDownload(digest))
            try folder.keep(digest)
            #expect(folder.has(digest))
        }
        #expect(!FileManager.default.fileExists(atPath: folder.download(digest).path))
    }

    @Test("cleanup keeps everything a wanted download left to resume from and drops an unwanted one whole")
    func cleanupKeepsResumableDownloads() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "potoo-partial-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = InstallFolder(root: root)
        let wanted: Digest = "fake:wanted"
        let unwanted: Digest = "fake:unwanted"
        var resumable: [URL] = []
        for digest in [wanted, unwanted] {
            let download = try folder.startDownload(digest)
            let partial = download.deletingLastPathComponent().appending(path: ".chunk.transport-id.partial")
            try Data("half".utf8).write(to: partial)
            resumable.append(partial)
        }
        folder.collect(keeping: InstallFolder.Protected(digests: [wanted]))
        #expect(FileManager.default.fileExists(atPath: resumable[0].path))
        #expect(!FileManager.default.fileExists(atPath: resumable[1].deletingLastPathComponent().path))
    }

    @Test("two roles carrying the same bytes are one chunk")
    func sameBytesTwice() {
        let device = DeviceInfo(id: "d", deviceClass: .iPhone, os: OSVersion(26), gpuArchitecture: "apple9")
        let artifact = ArtifactManifest(engine: "fake", engineCommit: "c", title: "t", gameBuild: "1", buildKey: "fake:k", chunks: [
            Chunk(role: .gameData, digest: "fake:x", size: 4),
            Chunk(role: .dlc, digest: "fake:x", size: 4),
            Chunk(role: .code, digest: "fake:y", size: 2),
        ])
        #expect(artifact.uniqueChunks(for: device).map(\.digest) == ["fake:x", "fake:y"])
    }
}
