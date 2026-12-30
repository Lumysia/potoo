import EngineTools
import Foundation
@testable import NXNativeBuild
import PotooBuildHost
import PotooInterface
import PotooKeeping
import PotooNxnative
import PotooParts
import Testing

@Suite(.timeLimit(.minutes(1)))
struct RemadePartsTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "remade-\(UUID().uuidString)")

    private func engine(_ commit: String, chain: String, inputs: [String: String], packs: Bool = false) throws {
        let checkout = root.appending(path: "engines/\(commit)")
        for folder in ["scripts", "dm/gfx/tools"] {
            try FileManager.default.createDirectory(at: checkout.appending(path: folder), withIntermediateDirectories: true)
        }
        let cases = inputs.sorted { $0.key < $1.key }.map { "\($0.key)) echo \($0.value);;" }.joined(separator: " ")
        let tool = "[ \"$1\" = --inputs ] || { echo \(chain); exit; }\ncase \"$DM_GAME\" in \(cases) *) exit 1;; esac\n"
        try Data(tool.utf8).write(to: checkout.appending(path: "dm/gfx/tools/dmsh_chain.py"))
        guard packs else { return }
        try FileManager.default.createDirectory(at: checkout.appending(path: "dm/tools"), withIntermediateDirectories: true)
        let packer = "shift; image=$1; out=$2; shift 2\nmkdir -p \"$out\"; echo \"packed $*\" > \"$out/$(basename \"$image\")\"\n[ $# = 0 ] || echo base > \"$out/$(basename \"$image\" .img).base\"\n"
        try Data(packer.utf8).write(to: checkout.appending(path: "dm/tools/shader_pack.py"))
    }

    private func artifact(_ title: TitleID, commit: String, library: String..., size: Int64 = 1000) throws -> ArtifactManifest {
        let entries = [PartList.Entry(path: "Game.app", chunk: "code", form: .archive)] + library.map { PartList.Entry(path: $0, chunk: Digest($0), form: .file) }
        let chunks = [Chunk(role: .code, digest: "code", size: 100)] + library.map { Chunk(role: .shaderLibrary, digest: Digest($0), size: size) }
        return ArtifactManifest(engine: NXNativeBuilder.id, engineCommit: commit, title: title, gameBuild: "build", buildKey: "key", chunks: chunks, engineData: try PartList(entries: entries).engineData())
    }

    private func remade(_ builder: NXNativeBuilder, _ artifact: ArtifactManifest, at commit: String) async -> Set<ChunkRole>? {
        await builder.nextParts(after: artifact, at: commit).map { Set($0.filter(\.isRemade).map(\.chunk.role)) }
    }

    @Test func theLibraryIsMadeAgainWhenTheChainOrTheGamesOwnInputsChanged() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let puzzle: TitleID = "0100000000010000", racer: TitleID = "0100000000020000"
        try engine("aaaaaa1", chain: "111", inputs: [puzzle.rawValue: "p1", racer.rawValue: "r1"])
        try engine("aaaaaa2", chain: "111", inputs: [puzzle.rawValue: "p1", racer.rawValue: "r2"])
        try engine("aaaaaa3", chain: "222", inputs: [puzzle.rawValue: "p1", racer.rawValue: "r2"])
        let builder = NXNativeBuilder(config: NXNativeConfig(repository: "/nowhere", python: "/bin/sh", keys: "/keys"), root: root)
        let made = try artifact(puzzle, commit: "aaaaaa1", library: "shaders/b-111.img")
        #expect(await remade(builder, made, at: "aaaaaa1") == [])
        #expect(await remade(builder, made, at: "aaaaaa2") == [.code])
        #expect(await remade(builder, made, at: "aaaaaa3") == [.code, .shaderLibrary])
        #expect(try await remade(builder, artifact(racer, commit: "aaaaaa1", library: "shaders/b-111.img"), at: "aaaaaa2") == [.code, .shaderLibrary])
        #expect(try await remade(builder, artifact(puzzle, commit: "aaaaaa1"), at: "aaaaaa3") == [.code])
        #expect(try await remade(builder, artifact(puzzle, commit: "aaaaaa1", library: "shaders/vk"), at: "aaaaaa3") == nil)
        #expect(await remade(builder, made, at: "bbbbbb1") == nil)
        #expect(try await remade(builder, artifact("0100000000030000", commit: "aaaaaa1", library: "shaders/b-111.img"), at: "aaaaaa2") == nil)
    }

    @Test func aForecastOutlivesTheEngineVersionTheBuildWasMadeWith() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let game: TitleID = "0100000000010000", other: TitleID = "0100000000020000"
        try engine("aaaaaa1", chain: "111", inputs: [game.rawValue: "p1", other.rawValue: "r1"], packs: true)
        try engine("aaaaaa2", chain: "111", inputs: [game.rawValue: "p1", other.rawValue: "r1"], packs: true)
        let repository = root.appending(path: "repository")
        let environment = ToolEnvironment(path: "/usr/bin:/bin")
        let git = { (arguments: [String]) in try await Tool.output("/usr/bin/git", ["-C", repository.path] + arguments, environment: environment) }
        try FileManager.default.copyItem(at: root.appending(path: "engines/aaaaaa1"), to: repository)
        try Data().write(to: repository.appending(path: "scripts/build"))
        _ = try await git(["init", "--quiet"])
        _ = try await git(["add", "."])
        _ = try await git(["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "--quiet", "-m", "engine"])
        let removed = try await git(["rev-parse", "HEAD"])
        let config = NXNativeConfig(repository: repository.path, python: "/bin/sh", keys: "/keys")
        let made = try artifact(game, commit: removed, library: "shaders/b-111.img"), gone = try artifact(other, commit: "bbbbbb1", library: "shaders/b-111.img")

        let builder = NXNativeBuilder(config: config, root: root)
        #expect(await remade(builder, made, at: "aaaaaa2") == nil)
        #expect(try await builder.learn(from: [made, gone]))
        #expect(await remade(builder, made, at: "aaaaaa2") == [.code])
        #expect(!builder.isReady(removed))
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "engines-removed").path) == [])
        #expect(try await !builder.learn(from: [made]))
        #expect(await remade(NXNativeBuilder(config: config, root: root), made, at: "aaaaaa2") == [.code])
    }

    @Test func aLibrarysNextPackIsForecastFromTheOneDevicesHave() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let game: TitleID = "0100000000010000"
        try engine("aaaaaa1", chain: "111", inputs: [game.rawValue: "p1"])
        try engine("aaaaaa2", chain: "111", inputs: [game.rawValue: "p1"], packs: true)
        try engine("aaaaaa3", chain: "222", inputs: [game.rawValue: "p1"], packs: true)
        let builder = NXNativeBuilder(config: NXNativeConfig(repository: "/nowhere", python: "/bin/sh", keys: "/keys"), root: root)
        let phone = DeviceInfo(id: "phone", deviceClass: .iPhone, os: OSVersion(26), gpuArchitecture: "g17p")
        let estimate = { (made: ArtifactManifest, commit: String) async throws -> GameUpdate.Estimate in
            let parts = try #require(await builder.nextParts(after: made, at: commit))
            return GameUpdate.Estimate(from: made, to: NextBuild(engine: made.engine, platform: .iOS, sources: [], parts: parts), on: phone)
        }
        #expect(try await estimate(artifact(game, commit: "aaaaaa1", library: "shaders/b-111.img"), "aaaaaa2") == GameUpdate.Estimate(download: 100 + 240, remakesShaders: false))
        #expect(try await estimate(artifact(game, commit: "aaaaaa1", library: "shaders/b-111.img"), "aaaaaa3") == GameUpdate.Estimate(download: 100 + 240, remakesShaders: true))
        #expect(try await estimate(artifact(game, commit: "aaaaaa2", library: "shaders/b-111.img"), "aaaaaa3") == GameUpdate.Estimate(download: 100 + 70, remakesShaders: true))
        #expect(try await estimate(artifact(game, commit: "aaaaaa2", library: "shaders/b-111.img", "shaders/b-111.base"), "aaaaaa3") == GameUpdate.Estimate(download: 100 + 1000, remakesShaders: true))
    }

    @Test func aLibraryIsPackedOnWhatEarlierBuildsShipped() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try engine("aaaaaa2", chain: "222", inputs: [:], packs: true)
        let folder = root.appending(path: "shaders")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["b-222.img", "notes.txt"] { try Data("raw".utf8).write(to: folder.appending(path: name)) }
        let game: TitleID = "0100000000010000"
        let onBase = EarlierBuild(engineData: try artifact(game, commit: "x", library: "shaders/b-111.img", "shaders/b-111.base").engineData, files: ["shaders/b-111.img": URL(filePath: "/s/pack"), "shaders/b-111.base": URL(filePath: "/s/base")])
        let withoutItsBase = EarlierBuild(engineData: onBase.engineData, files: ["shaders/b-111.img": URL(filePath: "/s/pack")])
        let whole = EarlierBuild(engineData: try artifact(game, commit: "x", library: "shaders/b-000.img").engineData, files: ["shaders/b-000.img": URL(filePath: "/s/whole")])
        let packs = ShaderPacks(python: "/bin/sh", environment: ToolEnvironment(path: "/usr/bin:/bin"))
        _ = try await packs.pack(folder, with: root.appending(path: "engines/aaaaaa2"), earlier: [onBase, withoutItsBase, whole, onBase, whole]) { _ in }
        #expect(try String(contentsOf: folder.appending(path: "b-222.img"), encoding: .utf8) == "packed --base /s/pack /s/base --base /s/whole\n")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["b-222.base", "b-222.img", "notes.txt"])
    }

    @Test func packingShowsItsProgress() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try engine("aaaaaa2", chain: "222", inputs: [:], packs: true)
        let folder = root.appending(path: "shaders"), checkout = root.appending(path: "engines/aaaaaa2")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("raw".utf8).write(to: folder.appending(path: "b-222.img"))
        let tool = #"""
        mkdir -p "$3"; echo packed > "$3/b-222.img"
        [ "$SHADER_PACK_PROGRESS" = json ] && echo '{"ev": "progress", "step": "compressing", "done": 5, "total": 20, "unit": "B", "eta": 3.0}'
        echo "b-222.img: 20 bytes as 5"
        """#
        try Data(tool.utf8).write(to: checkout.appending(path: "dm/tools/shader_pack.py"))
        let (events, continuation) = AsyncStream.makeStream(of: EngineBuildEvent.self)
        let said = try await ShaderPacks(python: "/bin/sh", environment: ToolEnvironment(path: "/usr/bin:/bin")).pack(folder, with: checkout, earlier: []) { continuation.yield($0) }
        continuation.finish()
        #expect(said == ["b-222.img: 20 bytes as 5"])
        #expect(await events.reduce(into: []) { $0.append($1) } == [.stepProgress(EngineStepProgress(work: WorkProgress(done: 5, total: 20), detail: "compressing", countsBytes: true))])
    }

    @Test func aPackThatFailsSaysWhy() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try engine("aaaaaa2", chain: "222", inputs: [:], packs: true)
        let folder = root.appending(path: "shaders"), checkout = root.appending(path: "engines/aaaaaa2")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("raw".utf8).write(to: folder.appending(path: "b-222.img"))
        try Data("echo first; echo no room; exit 1\n".utf8).write(to: checkout.appending(path: "dm/tools/shader_pack.py"))
        let packs = ShaderPacks(python: "/bin/sh", environment: ToolEnvironment(path: "/usr/bin:/bin"))
        let failure = await #expect(throws: Reason.self) {
            try await packs.pack(folder, with: checkout, earlier: []) { _ in }
        }
        #expect(failure.map(String.init(describing:))?.contains("said=no room") == true)
        #expect(try String(contentsOf: folder.appending(path: "b-222.img"), encoding: .utf8) == "raw")
    }
}
