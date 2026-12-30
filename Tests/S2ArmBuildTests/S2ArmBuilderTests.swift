import Foundation
import PotooBuildHost
import PotooConsole
import PotooInterface
@testable import PotooNxnative
@testable import S2ArmBuild
import Synchronization
import Testing

struct S2ArmBuilderTests {
    @Test func aVersionIsFetchedOnceAndOnlyWhenItIsWhatWasNamed() async throws {
        let engine = try FakeRelease()
        defer { engine.remove() }
        #expect(!engine.builder.isReady(FakeRelease.commit))
        try await engine.builder.prepare(FakeRelease.commit)
        #expect(engine.builder.isReady(FakeRelease.commit))
        #expect(try FileManager.default.contentsOfDirectory(atPath: engine.root.appending(path: "output/s2arm/engines").path) == [FakeRelease.commit])
        await #expect(throws: Reason.self) { try await engine.builder.prepare("fedcba9") }

        let swapped = try FakeRelease(sha256: "other")
        defer { swapped.remove() }
        await #expect(throws: Reason.self) { try await swapped.builder.prepare(FakeRelease.commit) }
        #expect(!swapped.builder.isReady(FakeRelease.commit))
    }

    @Test func filesAreDescribedByTheEnginesOwnReader() async throws {
        let engine = try FakeRelease()
        defer { engine.remove() }
        let files = [try engine.file("a.nsp", "base 0100000000010000 0 aarch64"), try engine.file("b.nsp", "nothing"), try engine.file("c.nsp", "update 0100000000010800 65536 aarch64")]
        let found = try await engine.builder.describe(files.map { PackageSource(url: $0, format: .nsp) }, at: FakeRelease.commit, control: engine.root.appending(path: "control"))
        #expect(found.map { $0?.kind } == [.base, nil, .update])
        #expect(found.map { $0?.title } == [FakeRelease.title, nil, FakeRelease.title])
        #expect(found[2]?.version == 65536)
        #expect(found[0]?.names == ["en-US": "Lantern", "ja": "灯"])
        let cover = try #require(found[0]?.covers?["en-US"])
        #expect(FileManager.default.fileExists(atPath: cover.path))
        let busy = try engine.file("d.nsp", "busy")
        await #expect(throws: Reason.self) { try await engine.builder.describe([PackageSource(url: busy, format: .nsp)], at: FakeRelease.commit, control: engine.root) }
    }

    @Test func aGameThatTurns64BitWithAnUpdateIsOfferedFromThere() async throws {
        let engine = try FakeRelease()
        defer { engine.remove() }
        let files = [try engine.file("a.nsp", "base 0100000000010000 0 aarch32"), try engine.file("b.nsp", "update 0100000000010800 65536 aarch64")]
        let found = try await engine.builder.describe(files.map { PackageSource(url: $0, format: .nsp) }, at: FakeRelease.commit, control: engine.root.appending(path: "control"))
        #expect(found.map { $0?.kind } == [.base, .update])
        let again = S2ArmBuilder(config: engine.builder.config, root: engine.root.appending(path: "output"))
        for builder in [engine.builder, again] {
            #expect(builder.devices(for: FakeRelease.title, version: 0, at: FakeRelease.commit).isEmpty)
            #expect(builder.devices(for: FakeRelease.title, version: 65536, at: FakeRelease.commit) == [.mac])
        }
    }

    @Test func aGameIsBuiltIntoPartsADeviceCanLay() async throws {
        let engine = try FakeRelease()
        defer { engine.remove() }
        _ = try engine.file("a.nsp", "base 0100000000010000 0 aarch64")
        let output = try await engine.builder.build(engine.job()) { _ in }
        #expect(output.gameBuild == GameBuildID("01AB" + String(repeating: "0", count: 28)))
        #expect(output.parts.map(\.path) == ["engine/S2ArmGame.app", "game", "game/romfs.std", "game/shaders"])
        #expect(output.parts.map(\.role) == [.code, .code, .gameData, .shaderLibrary])
        let laid = engine.root.appending(path: "laid")
        try Ustar.extract(output.parts[1].file, into: laid)
        #expect(try FileManager.default.contentsOfDirectory(atPath: laid.path).sorted() == ["aoc", "ctl", "exefs"])
        #expect(try String(contentsOf: laid.appending(path: "aoc/1/data"), encoding: .utf8) == "dlc\n")
        let program = engine.root.appending(path: "program")
        try Ustar.extract(output.parts[0].file, into: program)
        #expect(FileManager.default.isExecutableFile(atPath: program.appending(path: "Contents/MacOS/s2arm-host").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: engine.job().workFolder.path) == ["cache"])
    }

    #if canImport(Darwin)
    @Test func pipelinesAreSentCompressedAsTheEngineReadsThem() async throws {
        let engine = try FakeRelease()
        defer { engine.remove() }
        _ = try engine.file("a.nsp", "base 0100000000010000 0 aarch64")
        let output = try await engine.builder.build(engine.job()) { _ in }
        let laid = engine.root.appending(path: "laid")
        try Ustar.extract(#require(output.parts.last).file, into: laid)
        let pipelines = laid.appending(path: "direct/pipelines")
        #expect(try FileManager.default.contentsOfDirectory(atPath: pipelines.path) == ["p1.mtl4archive.lzfse"])
        let archive = try NSData(contentsOf: pipelines.appending(path: "p1.mtl4archive.lzfse"), options: []).decompressed(using: .lzfse)
        #expect(String(decoding: archive as Data, as: UTF8.self) == "pipeline\n")
    }
    #endif

    @Test func whatTheEngineSaysStoppedItIsTheReason() async throws {
        let engine = try FakeRelease()
        defer { engine.remove() }
        _ = try engine.file("b.nsp", "update 0100000000010800 65536 aarch64")
        let events = Mutex<[EngineBuildEvent]>([])
        let failure = await #expect(throws: EngineFailure.self) { try await engine.builder.build(engine.job()) { event in events.withLock { $0.append(event) } } }
        #expect(failure?.step == "checking the inputs")
        #expect(failure?.reason.details["error"] == "the game itself is missing")
        #expect(events.withLock { $0.count } == 2)
        #expect(events.withLock { $0.last } == .stepEnded(StepOutcome(name: "checking the inputs", ok: false, summary: "", elapsed: .zero)))
    }
}
