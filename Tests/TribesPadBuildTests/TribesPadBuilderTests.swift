import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import PotooParts
import PotooTribesPad
import Synchronization
import Testing
@testable import TribesPadBuild

struct TribesPadBuilderTests {
    /// The port's source, with a script that packs the installer it was given into its app.
    private struct FakePort {
        static let commit = "0123456789abcdef0123456789abcdef01234567"
        private static let script = """
        [ "$*" = "--platform macos --games tribes2 --no-zip" ] || exit 2
        echo "==> Python environment"; echo "==> Open-source dependencies"; echo "==> Translating the game (6 minutes)"
        app=generated/macos-engine-hw/TribesPad.app/Contents
        touch "$HOME/cache"; mkdir -p $app/MacOS $app/Resources build; cp ref/downloads/tribes2gsi.exe $app/Resources/game; echo port > $app/MacOS/TribesPad
        [ ! -f fails ] || { echo dirty > scripts/left; exit 1; }
        """

        let root = FileManager.default.temporaryDirectory.appending(path: "tribespad-\(UUID().uuidString)", directoryHint: .isDirectory)
        let config: TribesPadConfig
        var tools: HostTools { HostTools(caches: root.appending(path: "caches")) }
        var homebrew: String { root.appending(path: "homebrew").path }

        init(built: Bool = false) async throws {
            let made = root.appending(path: "made"), installer = root.appending(path: "packages/any name.exe")
            func write(_ text: String, _ file: URL) throws {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: file)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            }
            try write("installer", installer)
            try write("", root.appending(path: "packages/.DS_Store"))
            let digest = try Digest.sha256(ofFile: installer).rawValue.dropFirst(7)
            try write(#"{"files": [{"name": "other.zip", "sha256": "00", "bytes": 1}, {"name": "tribes2gsi.exe", "sha256": "\#(digest)", "bytes": 9}]}"#, made.appending(path: "inputs-manifest.json"))
            try write(#"{"requirements": {"tools": [{"name": "/opt/homebrew/Cellar/llvm@20/20.1.8/bin/clang"}, {"name": "zstd"}]}}"#, made.appending(path: "padmint.json"))
            try write(Self.script, made.appending(path: "scripts/build-tribespad.sh"))
            try write("icon", made.appending(path: TribesPadSource.icon))
            for tool in ["Cellar/llvm@20/20.1.8/bin/clang", "bin/cmake", "bin/ninja", "bin/7zz", "bin/zstd"] { try write("", root.appending(path: "homebrew/\(tool)")) }
            try write("elsewhere", root.appending(path: "ready/TribesPad.app/Contents/MacOS/TribesPad"))
            let archive = root.appending(path: TribesPadConfig.archive)
            _ = try await Tool.output("/usr/bin/env", ["tar", "-czf", archive.path, "-C", made.path, "."], environment: TribesPadConfig.unpacking)
            config = TribesPadConfig(releases: [Self.commit: Download(url: archive.absoluteString, sha256: try .sha256(ofFile: archive))], built: built ? [Self.commit: root.appending(path: "ready/TribesPad.app").path] : nil)
        }

        var builder: TribesPadBuilder { TribesPadBuilder(config: config, tools: tools, xcodes: Xcodes(), homebrew: homebrew) }

        var job: EngineJob {
            let manifest = BuildManifest(title: TribesPadGame.title, engine: .tribesPad, engineCommit: Self.commit, target: BuildTarget(platform: .macOS, minimumOS: OSVersion(26)), base: "sha256:00112233445566778899aabbccddeeff0123")
            return EngineJob(manifest: manifest, buildKey: "key", workFolder: root.appending(path: "work"), outputFolder: root.appending(path: "out"), packageFolder: root.appending(path: "packages"), codeMods: [])
        }

        func program(of output: EngineOutput) async throws -> String {
            let part = try #require(output.parts.first { $0.path == TribesPadGame.app }), laid = root.appending(path: "laid")
            try FileManager.default.createDirectory(at: laid, withIntermediateDirectories: true)
            _ = try await Tool.output("/usr/bin/env", ["tar", "-xf", part.file.path, "-C", laid.path], environment: TribesPadConfig.unpacking)
            return try String(contentsOf: laid.appending(path: "Contents/MacOS/TribesPad"), encoding: .utf8)
        }

        var source: URL { tools.engines.appending(path: "tribespad/\(Self.commit)/source", directoryHint: .isDirectory) }
        /// What lies in the version's folder.
        var version: [String] { get throws { try FileManager.default.contentsOfDirectory(atPath: source.deletingLastPathComponent().path) } }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    @Test func onlyThePublishersInstallerIsTheGame() async throws {
        let port = try await FakePort()
        defer { port.remove() }
        let other = port.root.appending(path: "other.exe")
        try Data("somebody ".utf8).write(to: other)
        let files = [other, port.root.appending(path: "packages/any name.exe")].map { PackageSource(url: $0, format: .pcInstaller) }
        let found = try await port.builder.describe(files, at: FakePort.commit, control: port.root.appending(path: "control"))
        #expect(found[0] == nil && found[1]?.title == "PC-TRIBES-2")
        let cover = try #require(found[1]?.covers?["en-US"])
        #expect(try String(contentsOf: cover, encoding: .utf8) == "icon")
    }

    @Test func theBuildIsTheAppItsScriptMadeAndLeavesNothingBehind() async throws {
        let port = try await FakePort()
        defer { port.remove() }
        let steps = Steps(), output = try await port.builder.build(port.job) { steps.take($0) }
        #expect(try await port.program(of: output) == "port\n")
        #expect(output.gameBuild == "tribes2-001122334455")
        #expect(steps.names == ["tools", "translating", "packing"] && steps.ended == steps.names)
        #expect(try port.version == ["source"])
        #expect(!FileManager.default.fileExists(atPath: port.source.appending(path: "generated").path))
    }

    @Test func aFailedBuildLeavesTheSourceAsItWas() async throws {
        let port = try await FakePort()
        defer { port.remove() }
        let builder = port.builder
        try await builder.prepare(FakePort.commit)
        try Data().write(to: port.source.appending(path: "fails"))
        await #expect(throws: EngineFailure.self) { try await builder.build(port.job) { _ in } }
        #expect(try port.version == ["source"])
        #expect(!FileManager.default.fileExists(atPath: port.source.appending(path: "scripts/left").path))
    }

    @Test func anAppBuiltElsewhereNeedsNoToolsHere() async throws {
        let port = try await FakePort(built: true)
        defer { port.remove() }
        try FileManager.default.removeItem(atPath: port.homebrew)
        let output = try await port.builder.build(port.job) { _ in }
        #expect(try await port.program(of: output) == "elsewhere")
        #expect(FileManager.default.fileExists(atPath: port.root.appending(path: "ready/TribesPad.app/Contents/MacOS/TribesPad").path))
    }

    @Test func missingToolsAreNamedByTheirPackages() async throws {
        let port = try await FakePort()
        defer { port.remove() }
        for tool in ["Cellar", "bin/7zz"] { try FileManager.default.removeItem(atPath: "\(port.homebrew)/\(tool)") }
        let failure = await #expect(throws: EngineFailure.self) { try await port.builder.build(port.job) { _ in } }
        #expect(failure?.reason == .hostToolsNeeded.with(["tools": "llvm@20 sevenzip"]))
    }
}

private final class Steps: Sendable {
    private let found = Mutex<(started: [String], ended: [String])>(([], []))
    var names: [String] { found.withLock { $0.started } }
    var ended: [String] { found.withLock { $0.ended } }

    func take(_ event: EngineBuildEvent) {
        switch event {
        case .stepStarted(let name, _, _, _): found.withLock { $0.started.append(name) }
        case .stepEnded(let step): found.withLock { $0.ended.append(step.name) }
        default: break
        }
    }
}
