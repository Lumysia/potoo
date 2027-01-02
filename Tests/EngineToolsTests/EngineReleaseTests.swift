import EngineReleases
import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import Testing

struct EngineReleaseTests {
    private func release(_ commit: String, packages: [String] = []) -> EngineRelease {
        EngineRelease(version: EngineVersion(name: commit, commit: commit), python: EngineRelease.Python(version: "3.13", packages: packages))
    }

    @Test func aHostKeepsTheReleasesItUsesAndTheNewestLast() {
        let known = [release("a"), release("b"), release("c")]
        #expect(known.adding(release("d")) { $0 == "b" }.map(\.version.commit) == ["b", "d"])
        #expect(known.adding(release("a")) { $0 == "c" }.map(\.version.commit) == ["c", "a"])
        #expect([].adding(release("a")) { _ in true }.map(\.version.commit) == ["a"])
    }

    @Test func versionsThatNeedTheSameToolsShareThem() throws {
        let source = try #require(EngineSource(origin: "/origin", engine: "test", releases: [release("a", packages: ["one"]), release("b"), release("c")], tools: URL(filePath: "/tools")))
        #expect(source.toolset(at: "b") == source.toolset(at: "c"))
        #expect(source.toolset(at: "a") != source.toolset(at: "c"))
        #expect(source.toolset(at: "being-tried") == source.toolset(at: "c"))
        #expect(EngineSource(origin: "/origin", engine: "test", releases: [], tools: URL(filePath: "/tools")) == nil)
    }

    @Test func aReleaseThatBeganToSayItsSizesKeepsTheToolsItShares() throws {
        func release(_ sizes: PythonEnvironment.Sizes?) -> EngineRelease {
            EngineRelease(version: EngineVersion(name: "a", commit: "a"), python: EngineRelease.Python(version: "3.13", packages: ["one"], sizes: sizes),
                          programs: EngineRelease.Programs(packages: [Download(url: "u", sha256: "s", bytes: sizes.map { _ in 1 })]))
        }
        let tools = URL(filePath: "/tools"), before = release(nil), after = release(PythonEnvironment.Sizes(interpreter: 1, packages: [:]))
        #expect(before.toolset(for: "test", in: tools) == after.toolset(for: "test", in: tools))
    }

    @Test func releasesAreReadNewestFirstWithoutDrafts() async throws {
        let releases = GitHubReleases("org/engine") { _, _ in Data(#"""
        [{"tag_name": "1", "draft": false, "prerelease": false, "published_at": "2026-01-01T00:00:00Z", "assets": []},
         {"tag_name": "3", "draft": true, "prerelease": false, "published_at": null, "assets": []},
         {"tag_name": "2", "draft": false, "prerelease": true, "published_at": "2026-01-02T00:00:00Z", "assets": [
            {"name": "old.zip", "browser_download_url": "https://example.com/old.zip", "digest": null},
            {"name": "engine.json", "browser_download_url": "https://example.com/engine.json", "digest": "sha256:00"}]}]
        """#.utf8) }
        let found = try await releases.list()
        #expect(found.map(\.tag) == ["2", "1"])
        #expect(found[0].asset("engine.json") == Download(url: "https://example.com/engine.json", sha256: "sha256:00"))
        await #expect(throws: Reason.damagedFile.with(["file": "engine.json"])) { try await releases.contents(of: #require(found[0].asset("engine.json"))) }
        await #expect(throws: Reason.malformed.with(["commit": "2"])) { try await releases.commit(of: found[0]) }
    }
}
