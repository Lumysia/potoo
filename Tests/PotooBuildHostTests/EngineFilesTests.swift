import EngineTools
import Foundation
@testable import NX2PotooCommands
import PotooBuildHost
import PotooInterface
import PotooSystem
import PotooTestSupport
import Testing

struct EngineFilesTests {
    private let temporary = TemporaryFolder("engine-files")
    private var home: URL { temporary.url.appending(path: "BuildHost") }
    private let environment = ToolEnvironment(path: "/usr/bin:/bin")

    private func git(_ folder: URL, _ arguments: [String]) async throws -> String {
        try await Tool.output("/usr/bin/git", ["-C", folder.path] + arguments, environment: environment).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func write(_ text: String, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func has(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    /// A repository with one version of an engine, and that version's commit.
    private func makeRepository(at folder: URL) async throws -> String {
        try write("build", to: folder.appending(path: "scripts/build.py"))
        _ = try await git(folder, ["init", "--quiet"])
        _ = try await git(folder, ["add", "."])
        _ = try await git(folder, ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "--quiet", "-m", "one"])
        return try await git(folder, ["rev-parse", "HEAD"])
    }

    @Test func anEngineStaysReadyWhicheverFolderBuildsGoTo() async throws {
        let repository = temporary.url.appending(path: "repository"), commit = try await makeRepository(at: repository)
        let engine = EngineFolder(engine: LocalHostSettings.firstEngine, in: home)
        try write(#"{"repository": "\#(repository.path)", "python": "python3", "keys": "", "path": "/usr/bin:/bin"}"#, to: engine.setup)
        try engine.versions.write([EngineVersion(name: "1.0", commit: commit)])

        let before = try #require(try HostPlaces(home: home, output: temporary.url.appending(path: "one")).setups().first { $0.builder.traits.engine == engine.engine })
        try await before.builder.prepare(commit)
        #expect(before.builder.isReady(commit))
        let after = try #require(try HostPlaces(home: home, output: temporary.url.appending(path: "two")).setups().first { $0.builder.traits.engine == engine.engine })
        #expect(after.builder.isReady(commit))
    }

    private func checkouts(in root: URL) -> EngineCheckouts {
        EngineCheckouts(repository: root.appending(path: "nxnative/repository").path, folder: root.appending(path: "engines"), holds: "scripts", environment: environment)
    }

    @Test func enginesInBuildsFoldersAreMovedInOnceAndNothingElseIsTouched() async throws {
        let first = home.appending(path: "Builds"), chosen = temporary.url.appending(path: "Drive/Mine"), stranger = temporary.url.appending(path: "Work")
        let commit = try await makeRepository(at: first.appending(path: "nxnative/repository"))
        _ = try await checkouts(in: first).checkout(commit)
        for (folder, files) in [first: ["host.sqlite", "chunks/a"], chosen: ["in-use.json", "chunks/b", "letter.txt", "nxnative/repository/HEAD", "ppsspp/engines/2/engine"], stranger: ["engines/mine"]] {
            for file in files { try write(file, to: folder.appending(path: file)) }
        }

        let files = EngineFiles(home: home)
        try files.takeIn(from: [chosen, first, stranger])
        let moved = checkouts(in: files.folder), version = try #require(moved.existing(commit))
        #expect(try await git(version, ["status", "--porcelain"]) == "", "git still knows the version and its clone by each other")
        #expect(has(files.folder.appending(path: "ppsspp/engines/2/engine")))
        #expect(try FileManager.default.contentsOfDirectory(atPath: first.path).sorted() == ["chunks", "host.sqlite"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: chosen.path).sorted() == ["chunks", "in-use.json", "letter.txt"])
        #expect(has(stranger.appending(path: "engines/mine")))

        try write("old", to: chosen.appending(path: "engines/\(commit)/scripts/build.py"))
        try files.takeIn(from: [chosen, first])
        #expect(!has(chosen.appending(path: "engines")) && moved.existing(commit) != nil)
        try await moved.remove(commit)
        #expect(moved.existing(commit) == nil)
        #expect(try await moved.checkout(commit) == version)
    }
}
