import Foundation
import PotooBuildHost
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct TidyingTests {
    private let fixture: HostFixture
    private var host: BuildService { fixture.host }

    init() throws {
        fixture = try HostFixture()
    }

    private func move(to commits: String...) async throws {
        let versions = (["abc1234"] + commits).enumerated().map { EngineVersion(name: "1.0+potoo.\($0 + 1)", commit: $1) }
        _ = await host.use([EngineSetup(builder: fixture.engine, versions: versions)])
        try await host.fetchEngines()
        await host.waitUntilIdle()
    }

    @discardableResult
    private func build(_ manifest: BuildManifest, for device: String = "phone", architecture: String = "applegpu_g17p") async throws -> ArtifactManifest {
        let request = fixture.request(manifest, device: device, architecture: architecture)
        try await host.receive(request, from: "alice")
        await host.waitUntilIdle()
        let answer = try #require(fixture.transport.messages(BuildFinished.self).first { $0.request == request.id })
        guard case .built(let artifact) = answer.result else { throw Reason.buildFailed }
        return artifact
    }

    private func install(_ artifacts: ArtifactManifest..., on device: DeviceRef = "phone") async throws {
        try await host.hold(HeldChunks(device: device, chunks: Array(Set(artifacts.flatMap(\.chunks).map(\.digest)))), from: "alice")
        await host.waitUntilIdle()
    }

    private func stored() async throws -> Set<Digest> { Set(try await host.activity().builds.map { Digest($0.id) }) }

    private var snapshots: Int { ((try? FileManager.default.contentsOfDirectory(atPath: host.layout.snapshots.path)) ?? []).count }

    @Test func aNewerBuildReplacesTheOneBeforeOnceNoDeviceIsFetchingIt() async throws {
        defer { fixture.cleanUp() }
        let base = try await fixture.source("game.nsp", "0100000000010000 base 0")
        let first = try await build(fixture.manifest(base: base))
        try await build(fixture.manifest(base: base), for: "tablet")
        try await install(first)
        try await move(to: "new0002")
        #expect(try await stored() == [first.buildKey])

        let second = try await build(fixture.manifest(base: base, engineCommit: "new0002"))
        #expect(try await stored() == [first.buildKey, second.buildKey])
        try await install(first, on: "tablet")
        #expect(try await stored() == [second.buildKey])
        #expect(snapshots == 1)
        for chunk in second.chunks { #expect(try await host.storedFile(of: chunk.digest) != nil) }
    }

    @Test func aDeviceThatAsksForTheNewerBuildNoLongerKeepsTheOlderOne() async throws {
        defer { fixture.cleanUp() }
        let base = try await fixture.source("game.nsp", "0100000000010000 base 0")
        try await build(fixture.manifest(base: base))
        try await move(to: "new0002")
        let second = try await build(fixture.manifest(base: base, engineCommit: "new0002"))
        #expect(try await stored() == [second.buildKey])
    }

    @Test func aDeviceThatHasANewerBuildIsNotFetchingAnOlderOne() async throws {
        defer { fixture.cleanUp() }
        let base = try await fixture.source("game.nsp", "0100000000010000 base 0")
        try await build(fixture.manifest(base: base))
        try await move(to: "new0002")
        let second = try await build(fixture.manifest(base: base, engineCommit: "new0002"), for: "tablet")
        #expect(try await stored().count == 2)
        try await install(second)
        #expect(try await stored() == [second.buildKey])
    }

    @Test func aBuildOfOtherFilesStaysWhileADeviceHasIt() async throws {
        defer { fixture.cleanUp() }
        let base = try await fixture.source("game.nsp", "0100000000010000 base 0")
        let mod = try await fixture.codeMod("mod.ips", "patch")
        let modded = try await build(fixture.manifest(base: base, codeMods: [mod]))
        try await install(modded)
        let plain = try await build(fixture.manifest(base: base), for: "tablet")
        try await install(plain, on: "tablet")
        #expect(try await stored() == [modded.buildKey, plain.buildKey])
        try await build(fixture.manifest(base: base))
        try await install(plain)
        #expect(try await stored() == [plain.buildKey])
    }

    @Test func anArchiveGoesWithItsBuild() async throws {
        defer { fixture.cleanUp() }
        fixture.engine.makePipelines()
        let base = try await fixture.source("game.nsp", "0100000000010000 base 0")
        let first = try await build(fixture.manifest(base: base))
        let archive = try #require(fixture.transport.messages(PipelineReady.self).first).chunk
        try await move(to: "new0002")
        try await build(fixture.manifest(base: base, engineCommit: "new0002"), for: "tablet", architecture: "applegpu_g16s")
        try await install(first)
        #expect(try await stored().contains(first.buildKey))
        #expect(try await host.storedFile(of: archive.digest) != nil)
        try await host.hold(HeldChunks(device: "phone", chunks: first.chunks.map(\.digest) + [archive.digest]), from: "alice")
        await host.waitUntilIdle()
        #expect(try await stored().count == 1)
        #expect(try await host.storedFile(of: archive.digest) == nil)
    }

    @Test func theFolderOfAFailedJobGoesWhenANewerBuildIsThere() async throws {
        defer { fixture.cleanUp() }
        let base = try await fixture.source("game.nsp", "0100000000010000 base 0")
        let mod = try await fixture.codeMod("mod.ips", "patch")
        fixture.engine.failNext(at: "compile")
        await #expect(throws: Reason.buildFailed) { try await build(fixture.manifest(base: base, codeMods: [mod])) }
        let folder = host.layout.job(try await host.jobs()[0].id)
        #expect(FileManager.default.fileExists(atPath: folder.path))
        try await build(fixture.manifest(base: base))
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func aReplacedEngineVersionGoesOnceNoJobNeedsIt() async throws {
        defer { fixture.cleanUp() }
        let base = try await fixture.source("game.nsp", "0100000000010000 base 0")
        fixture.engine.hold()
        try await host.receive(fixture.request(fixture.manifest(base: base)), from: "alice")
        while !fixture.engine.isHeld { try await Task.sleep(for: .milliseconds(5)) }
        _ = await host.use([EngineSetup(builder: fixture.engine, versions: [EngineVersion(name: "1", commit: "abc1234"), EngineVersion(name: "2", commit: "new0002")])])
        try await host.fetchEngines()
        #expect(await host.hostEngines().map { $0.versions.map(\.commit) } == [["new0002"]])
        #expect(fixture.engine.isReady("abc1234"))
        fixture.engine.release()
        await host.waitUntilIdle()
        #expect(!fixture.engine.isReady("abc1234"))
        #expect(fixture.engine.isReady("new0002"))
        #expect(try await stored().count == 1)
    }

    @Test func aVersionNewerThanTheChosenOneStaysAndAnOlderOneCanComeBack() async throws {
        defer { fixture.cleanUp() }
        let versions = ["abc1234", "new0002", "new0003"].enumerated().map { EngineVersion(name: "\($0)", commit: $1) }
        func choose(_ commit: String) async throws -> [String] {
            _ = await host.use([EngineSetup(builder: fixture.engine, versions: versions, setting: .version(commit: commit))])
            try await host.fetchEngines()
            await host.waitUntilIdle()
            return versions.map(\.commit).filter(fixture.engine.isReady)
        }
        #expect(try await choose("new0002") == ["new0002", "new0003"])
        #expect(try await choose("abc1234") == ["abc1234", "new0002", "new0003"])
        #expect(await host.offers().map(\.current) == ["abc1234"])
    }

    @Test func aReplacedVersionStaysUntilTheNewOneIsHere() async throws {
        defer { fixture.cleanUp() }
        fixture.engine.setUnreachable(["new0002"])
        await #expect(throws: Reason.self) { try await move(to: "new0002") }
        await host.waitUntilIdle()
        #expect(fixture.engine.isReady("abc1234"))
        #expect(await host.offers().map(\.current) == ["abc1234"])
    }

    @Test func nothingIsRemovedWhileAGamePlays() async throws {
        defer { fixture.cleanUp() }
        let base = try await fixture.source("game.nsp", "0100000000010000 base 0")
        let first = try await build(fixture.manifest(base: base))
        try await move(to: "new0002")
        try await build(fixture.manifest(base: base, engineCommit: "new0002"), for: "tablet")
        await host.pause(for: .hostPlaying)
        try await install(first)
        #expect(try await stored().count == 2)
        await host.pause(for: nil)
        await host.waitUntilIdle()
        #expect(try await stored().count == 1)
    }
}
