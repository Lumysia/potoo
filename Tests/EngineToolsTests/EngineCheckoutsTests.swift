@testable import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import Testing

struct EngineCheckoutsTests {
    private struct Repositories {
        let root = FileManager.default.temporaryDirectory.appending(path: "engine-\(UUID().uuidString)")
        var origin: URL { root.appending(path: "origin") }
        var clone: URL { root.appending(path: "clone") }
        let environment = ToolEnvironment(path: "/usr/bin:/bin")

        init() async throws {
            try FileManager.default.createDirectory(at: origin.appending(path: "scripts"), withIntermediateDirectories: true)
            _ = try await git(origin, ["init", "--quiet"])
            _ = try await commit("first")
            _ = try await git(root, ["clone", "--quiet", origin.path, clone.path])
        }

        func commit(_ text: String) async throws -> String {
            try Data(text.utf8).write(to: origin.appending(path: "scripts/build.py"))
            _ = try await git(origin, ["add", "."])
            _ = try await git(origin, ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "--quiet", "-m", text])
            return String(try await git(origin, ["rev-parse", "HEAD"]).prefix(9))
        }

        func git(_ folder: URL, _ arguments: [String]) async throws -> String {
            try await Tool.output("/usr/bin/git", ["-C", folder.path] + arguments, environment: environment)
        }

        var checkouts: EngineCheckouts { checkouts(of: clone) }

        func checkouts(of clone: URL, from source: EngineSource? = nil) -> EngineCheckouts {
            EngineCheckouts(repository: clone.path, folder: root.appending(path: "engines"), holds: "scripts", environment: environment, source: source)
        }
    }

    @Test func aCommitTheCloneLacksIsFetchedOnceForEveryoneWaiting() async throws {
        let repositories = try await Repositories()
        defer { try? FileManager.default.removeItem(at: repositories.root) }
        let commit = try await repositories.commit("second")
        let checkouts = repositories.checkouts
        async let one = checkouts.checkout(commit)
        async let other = checkouts.checkout(commit)
        let folders = try await [one, other]
        #expect(folders[0] == folders[1])
        #expect(try String(contentsOf: folders[0].appending(path: "scripts/build.py"), encoding: .utf8) == "second")
    }

    @Test func aRemovedCheckoutCanBeMadeAgain() async throws {
        let repositories = try await Repositories()
        defer { try? FileManager.default.removeItem(at: repositories.root) }
        let commit = try await repositories.commit("second")
        let checkouts = repositories.checkouts
        let folder = try await checkouts.checkout(commit)
        try await checkouts.remove(commit)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(checkouts.existing(commit) == nil)
        #expect(try await repositories.git(repositories.clone, ["worktree", "list"]).split(separator: "\n").count == 1)
        #expect(try await checkouts.checkout(commit) == folder)
    }

    @Test func aCommitNobodyHasIsNamedAndFoundOnceItExists() async throws {
        let repositories = try await Repositories()
        defer { try? FileManager.default.removeItem(at: repositories.root) }
        let checkouts = repositories.checkouts
        let error = await #expect(throws: Reason.self) { try await checkouts.checkout("0123456") }
        #expect(error?.code == Reason.engineVersionMissing.code)
        #expect(error?.details["commit"] == "0123456")
        #expect(try await checkouts.checkout(try await repositories.commit("later")).lastPathComponent.count == 9)
    }

    @Test func aVersionAHostWasEndedInTheMiddleOfIsMadeAfresh() async throws {
        let repositories = try await Repositories()
        defer { try? FileManager.default.removeItem(at: repositories.root) }
        let old = try await repositories.commit("old"), new = try await repositories.commit("new"), clone = repositories.clone
        _ = try await repositories.git(clone, ["fetch", "--quiet"])
        let engines = repositories.root.appending(path: "engines")
        for name in [old, new, "\(new).making"] {
            _ = try await repositories.git(clone, ["worktree", "add", "--no-checkout", "--lock", "--detach", engines.appending(path: name).path, name.replacing(".making", with: "")])
        }
        let folder = try await repositories.checkouts.checkout(new)
        #expect(try String(contentsOf: folder.appending(path: "scripts/build.py"), encoding: .utf8) == "new")
        #expect(try FileManager.default.contentsOfDirectory(atPath: engines.path) == [new])
        #expect(try await repositories.git(clone, ["worktree", "list"]).split(separator: "\n").count == 2)
    }

    @Test func onlyTheFilesOfTheVersionThatAreMissingAreFetched() async throws {
        let repositories = try await Repositories()
        defer { try? FileManager.default.removeItem(at: repositories.root) }
        for option in ["allowFilter", "allowAnySHA1InWant"] { _ = try await repositories.git(repositories.origin, ["config", "uploadpack.\(option)", "true"]) }
        try Data("kept".utf8).write(to: repositories.origin.appending(path: "scripts/kept.py"))
        for text in ["second", "third"] { _ = try await repositories.commit(text) }
        let environment = repositories.environment, whole = try await repositories.git(repositories.origin, ["rev-parse", "HEAD"])
        let repository = EngineRepository(folder: repositories.root.appending(path: "own"), environment: environment)
        let files = { () async throws in try await Tool.output("/usr/bin/git", ["-C", repository.folder.path, "cat-file", "--batch-check=%(objecttype)", "--batch-all-objects"], environment: environment).split(separator: "\n").count { $0 == "blob" } }
        try await repository.take(whole, from: repositories.origin.absoluteString)
        #expect(try await files() == 0)
        try await repository.complete(whole)
        #expect(try await files() == 2)
        #expect(try await repositories.git(repository.folder, ["rev-list", "--count", whole]) == "1")
        try FileManager.default.removeItem(at: repositories.origin)
        try await repository.complete(whole)
        try await repository.checkOut(whole, to: repositories.root.appending(path: "engines/\(whole)"))
    }

    @Test func aCommitTheCloneHasNeedsNoServer() async throws {
        let repositories = try await Repositories()
        defer { try? FileManager.default.removeItem(at: repositories.root) }
        let commit = String(try await repositories.git(repositories.clone, ["rev-parse", "HEAD"]).prefix(9))
        try FileManager.default.removeItem(at: repositories.origin)
        #expect(FileManager.default.fileExists(atPath: try await repositories.checkouts.checkout(commit).appending(path: "scripts/build.py").path))
    }
}
