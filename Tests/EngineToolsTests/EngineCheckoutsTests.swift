import EngineTools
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

        var checkouts: EngineCheckouts {
            EngineCheckouts(repository: clone.path, folder: root.appending(path: "engines"), holds: "scripts", environment: environment)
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

    @Test func aCommitTheCloneHasNeedsNoServer() async throws {
        let repositories = try await Repositories()
        defer { try? FileManager.default.removeItem(at: repositories.root) }
        let commit = String(try await repositories.git(repositories.clone, ["rev-parse", "HEAD"]).prefix(9))
        try FileManager.default.removeItem(at: repositories.origin)
        #expect(FileManager.default.fileExists(atPath: try await repositories.checkouts.checkout(commit).appending(path: "scripts/build.py").path))
    }
}
