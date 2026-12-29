import EngineTools
import Foundation
@testable import MacNativeBuild
import PotooBuildHost
import PotooInterface
import PotooMacNative
@testable import PotooNxnative
import Synchronization
import Testing

struct MacNativeBuilderTests {
    @Test func aVersionOffersOnlyTheGamesItsOwnTablesHave() async throws {
        let engine = try await FakeEngine()
        defer { engine.remove() }
        let builder = engine.builder
        #expect(!builder.isReady(engine.commit))
        #expect(builder.devices(for: FakeEngine.title, version: 65536, at: engine.commit).isEmpty)
        try await builder.prepare(engine.commit)
        #expect(builder.isReady(engine.commit))
        #expect(builder.devices(for: FakeEngine.title, version: 65536, at: engine.commit) == [.mac])
        #expect(builder.devices(for: FakeEngine.title, version: 0, at: engine.commit).isEmpty)
        #expect(builder.devices(for: FakeEngine.title, version: 131072, at: engine.commit).isEmpty)
        #expect(builder.devices(for: "0100000000020000", version: 0, at: engine.commit).isEmpty, "nothing says where it keeps its saves")
        #expect(builder.devices(for: "0100000000030000", version: 0, at: engine.commit).isEmpty)
    }

    @Test func filesAreDescribedByTheEnginesOwnReader() async throws {
        let engine = try await FakeEngine()
        defer { engine.remove() }
        let files = [try engine.file("a.nsp", "base 0100000000010000 0"), try engine.file("b.nsp", "nothing"), try engine.file("c.nsp", "update 0100000000010800 65536")]
        let found = try await engine.builder.describe(files.map { PackageSource(url: $0, format: .nsp) }, at: engine.commit, control: engine.root.appending(path: "control"))
        #expect(found.map { $0?.kind } == [.base, nil, .update])
        #expect(found.map { $0?.title } == [FakeEngine.title, nil, "0100000000010000"])
        #expect(found[2]?.version == 65536)
        #expect(found[0]?.covers?.keys.sorted() == ["en-US"])
    }

    @Test(arguments: [false, true]) func aGameIsBuiltIntoPartsADeviceCanLay(isOlder: Bool) async throws {
        let engine = try await FakeEngine(isOlder: isOlder)
        defer { engine.remove() }
        _ = try engine.file("a.nsp", "base 0100000000010000 0")
        _ = try engine.file("b.nsp", "update 0100000000010800 65536")
        let events = Mutex<[EngineBuildEvent]>([])
        let output = try await engine.builder.build(engine.job()) { event in events.withLock { $0.append(event) } }
        #expect(output.gameBuild == GameBuildID("000102030405060708090A0B0C0D0E0F"))
        #expect(output.parts.map(\.path) == ["game", "game/Game.app/Contents/Helpers/romfs.bin"])
        #expect(output.parts.map(\.isArchive) == [true, false])
        #expect(events.withLock { $0 }.contains { if case .stepEnded(let outcome) = $0 { outcome.name == "package" && outcome.ok } else { false } })
        let laid = engine.root.appending(path: "laid")
        try Ustar.extract(output.parts[0].file, into: laid)
        let port = try Wire.decode(MacNativePort.self, from: Data(contentsOf: laid.appending(path: "port.json")))
        #expect(port == MacNativePort(dataFolder: "Lantern", separatesDeviceSave: true))
        #expect(FileManager.default.isExecutableFile(atPath: laid.appending(path: "Game.app/Contents/MacOS/lantern").path))
        #expect(try Data(contentsOf: laid.appending(path: MacNativePort.control)) == Data("nacp".utf8))
        #expect(!FileManager.default.fileExists(atPath: laid.appending(path: "Game.app/Contents/Helpers/romfs.bin").path))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: laid.appending(path: "Game.app/Contents/Resources/romfs.bin").path) == "../Helpers/romfs.bin")
    }

    @Test func whatTheEngineSaysStoppedItIsTheReason() async throws {
        let engine = try await FakeEngine()
        defer { engine.remove() }
        _ = try engine.file("b.nsp", "update 0100000000010800 65536")
        let missing = await #expect(throws: EngineFailure.self) { try await engine.builder.build(engine.job()) { _ in } }
        #expect(missing?.reason.details["error"] == "the game itself is missing")
        _ = try engine.file("a.nsp", "base 0100000000010000 0!")
        let damaged = await #expect(throws: EngineFailure.self) { try await engine.builder.build(engine.job()) { _ in } }
        #expect(damaged?.step == "code")
        #expect(damaged?.reason.details["error"] == "the game is damaged")
    }

    @Test func itTakesTheNewestXcodeWithTheSDKItWantsWhosePathHasNoSpace() async throws {
        let xcodes = ["/Old/Xcode-25.4", "/Apps/Xcode-26.1", "/Big Disk/Xcode-27.3"].map { path in
            Xcode(developer: path, compiler: Compiler(version: String(path.suffix(4)), build: "1", metal: "1"))
        }
        let engine = try await FakeEngine(xcodes: xcodes)
        defer { engine.remove() }
        #expect(try await engine.builder.compiler(at: engine.commit)?.version == "26.1")
        let old = try await FakeEngine(xcodes: [xcodes[0]])
        defer { old.remove() }
        await #expect(throws: Reason.noCompiler.with(["version": "26"])) { try await old.builder.compiler(at: old.commit) }
    }

    @Test func aFolderItsLibrariesCannotBeMadeInIsRefused() {
        let config = MacNativeConfig(repository: "", python: "", keys: "", home: "/Volumes/Big Disk/engine")
        #expect(throws: Reason.self) { try config.prepareHome() }
    }
}
