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
            #"{"tag_name": "\#(manifest.tag)", "draft": false, "prerelease": false, "published_at": "2026-01-0\#(9 - index)T00:00:00Z", "assets": [{"name": "engine.json", "browser_download_url": "https://example.com/\#(index)", "digest": "\#(Digest.sha256(of: Data(manifest.contents.utf8)).rawValue)"}]}"#
        }
        return GitHubReleases("org/engine") { url, _ in
            if url.hasPrefix("https://api.github.com/") { return Data("[\(list.joined(separator: ","))]".utf8) }
            return Data(manifests[Int(url.split(separator: "/").last!)!].contents.utf8)
        }
    }

    private func manifest(_ format: Int, _ name: String) -> String {
        #"{"format": \#(format), "version": {"name": "\#(name)", "commit": "\#(commit)"}, "python": {"version": "3.13", "packages": ["lz4==4.4.5 --hash=sha256:00"]}, "programs": {"packages": [{"url": "https://example.com/a.conda", "sha256": "sha256:01"}], "releases": [], "libraries": []}}"#
    }

    @Test func aHostTakesTheNewestReleaseItCanRead() async throws {
        let found = try await NXNativeConfig.newest(of: releases([("gui-v9", "{}"), ("engine-3", #"{"format": 2, "something": "else"}"#), ("engine-2", manifest(1, "2")), ("engine-1", manifest(1, "1"))]))
        #expect(found.version == EngineVersion(name: "2", commit: commit))
        #expect(found.python?.packages == ["lz4==4.4.5 --hash=sha256:00"])
        #expect(found.programs?.packages == [Download(url: "https://example.com/a.conda", sha256: "sha256:01")])
    }

    @Test func withoutOneItCanReadTheHostSaysPotooIsTooOld() async {
        await #expect(throws: Reason.needsNewerApp) { try await NXNativeConfig.newest(of: releases([("engine-3", #"{"format": 2}"#)])) }
    }
}
