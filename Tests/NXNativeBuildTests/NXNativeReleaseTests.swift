import EngineReleases
import EngineTools
import Foundation
import NXNativeBuild
import PotooBuildHost
import PotooInterface
import Testing

struct NXNativeReleaseTests {
    private let commit = String(repeating: "ab", count: 20)

    private func releases(_ manifests: [(tag: String, contents: String)]) -> GitHubReleases {
        let list = manifests.enumerated().map { index, manifest in
            #"{"tag_name": "\#(manifest.tag)", "draft": false, "prerelease": \#(manifest.tag.hasSuffix("-rc")), "published_at": "2026-01-0\#(9 - index)T00:00:00Z", "assets": [{"name": "engine.json", "browser_download_url": "https://example.com/\#(index)", "digest": "\#(Digest.sha256(of: Data(manifest.contents.utf8)).rawValue)"}]}"#
        }
        return GitHubReleases("org/engine") { url, _ in
            if url.hasPrefix("https://api.github.com/") { return Data("[\(list.joined(separator: ","))]".utf8) }
            return Data(manifests[Int(url.split(separator: "/").last!)!].contents.utf8)
        }
    }

    private func manifest(_ format: Int, _ name: String, shaders: String = "one") -> String {
        #"{"format": \#(format), "shaders": "\#(shaders)", "version": {"name": "\#(name)", "commit": "\#(commit)"}, "python": {"version": "3.13", "packages": ["lz4==4.4.5 --hash=sha256:00"]}, "programs": {"packages": [{"url": "https://example.com/a.conda", "sha256": "sha256:01"}], "releases": [], "libraries": []}}"#
    }

    @Test func aHostTakesTheNewestReleaseItCanRead() async throws {
        let found = try await NXNativeConfig.newest(of: releases([("gui-v9", "{}"), ("engine-3", #"{"format": 2, "something": "else"}"#), ("engine-2", manifest(1, "2")), ("engine-1", manifest(1, "1"))]))
        #expect(found.version == EngineVersion(name: "2", commit: commit))
        #expect(found.python?.packages == ["lz4==4.4.5 --hash=sha256:00"])
        #expect(found.programs?.packages == [Download(url: "https://example.com/a.conda", sha256: "sha256:01")])
    }

    @Test func aHostThatKeepsItsShadersPassesOverReleasesWithOthers() async throws {
        let list = releases([("engine-4-rc", manifest(1, "4")), ("engine-3", manifest(1, "3", shaders: "two")), ("engine-2", manifest(1, "2")), ("engine-1", manifest(1, "1"))])
        #expect(try await NXNativeConfig.newest(of: list).version.name == "3")
        let current = EngineRelease(version: EngineVersion(name: "1", commit: commit), shaders: "one")
        #expect(try await NXNativeConfig.newest(of: list, withShadersOf: current).version.name == "2")
        let withdrawn = EngineRelease(version: EngineVersion(name: "0", commit: commit), shaders: "zero")
        #expect(try await NXNativeConfig.newest(of: list, withShadersOf: withdrawn) == withdrawn)
    }

    @Test func withoutOneItCanReadTheHostSaysPotooIsTooOld() async {
        await #expect(throws: Reason.needsNewerApp) { try await NXNativeConfig.newest(of: releases([("engine-3", #"{"format": 2}"#)])) }
    }
}
