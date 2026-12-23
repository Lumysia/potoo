import Foundation
@testable import NXNativeBuild
import PotooBuildHost
import PotooInterface
import PotooNxnative
import Testing

@Suite(.timeLimit(.minutes(1)))
struct RemadePartsTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "remade-\(UUID().uuidString)")

    private func engine(_ commit: String, chain: String, inputs: [String: String]) throws {
        let checkout = root.appending(path: "engines/\(commit)")
        for folder in ["scripts", "dm/gfx/tools"] {
            try FileManager.default.createDirectory(at: checkout.appending(path: folder), withIntermediateDirectories: true)
        }
        let cases = inputs.sorted { $0.key < $1.key }.map { "\($0.key)) echo \($0.value);;" }.joined(separator: " ")
        let tool = "[ \"$1\" = --inputs ] || { echo \(chain); exit; }\ncase \"$DM_GAME\" in \(cases) *) exit 1;; esac\n"
        try Data(tool.utf8).write(to: checkout.appending(path: "dm/gfx/tools/dmsh_chain.py"))
    }

    private func artifact(_ title: TitleID, commit: String, library: String?) throws -> ArtifactManifest {
        let entries = [NxnativeArtifact.Entry(path: "Game.app", chunk: "code", form: .archive)] + [library].compactMap(\.self).map { NxnativeArtifact.Entry(path: $0, chunk: "library", form: .file) }
        return ArtifactManifest(engine: NXNativeBuilder.id, engineCommit: commit, title: title, gameBuild: "build", buildKey: "key", chunks: [], engineData: try NxnativeArtifact(entries: entries).engineData())
    }

    @Test func theLibraryIsMadeAgainWhenTheChainOrTheGamesOwnInputsChanged() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let puzzle: TitleID = "0100000000010000", racer: TitleID = "0100000000020000"
        try engine("aaaaaa1", chain: "111", inputs: [puzzle.rawValue: "p1", racer.rawValue: "r1"])
        try engine("aaaaaa2", chain: "111", inputs: [puzzle.rawValue: "p1", racer.rawValue: "r2"])
        try engine("aaaaaa3", chain: "222", inputs: [puzzle.rawValue: "p1", racer.rawValue: "r2"])
        let builder = NXNativeBuilder(config: NXNativeConfig(repository: "/nowhere", engineCommit: "aaaaaa3", python: "/bin/sh", keys: "/keys"), root: root)
        let made = try artifact(puzzle, commit: "aaaaaa1", library: "shaders/b-111.img")
        #expect(await builder.remadeParts(of: made, at: "aaaaaa1") == [])
        #expect(await builder.remadeParts(of: made, at: "aaaaaa2") == [.code])
        #expect(await builder.remadeParts(of: made, at: "aaaaaa3") == [.code, .shaderLibrary])
        #expect(await builder.remadeParts(of: try artifact(racer, commit: "aaaaaa1", library: "shaders/b-111.img"), at: "aaaaaa2") == [.code, .shaderLibrary])
        #expect(await builder.remadeParts(of: try artifact(puzzle, commit: "aaaaaa1", library: nil), at: "aaaaaa3") == [.code])
        #expect(await builder.remadeParts(of: try artifact(puzzle, commit: "aaaaaa1", library: "shaders/vk"), at: "aaaaaa3") == nil)
        #expect(await builder.remadeParts(of: made, at: "bbbbbb1") == nil)
        #expect(await builder.remadeParts(of: try artifact("0100000000030000", commit: "aaaaaa1", library: "shaders/b-111.img"), at: "aaaaaa2") == nil)
    }
}
