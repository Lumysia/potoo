import EngineReleases
import EngineTools
import Foundation
import MacNativeBuild
import PotooInterface
import Testing

struct MacNativeReleaseTests {
    @Test func theNewestLauncherReleaseIsTakenThoughItIsAPrerelease() async throws {
        let commit = String(repeating: "cd", count: 20)
        let releases = GitHubReleases("org/ports") { url, _ in
            if url.hasSuffix("/commits/launcher-v1.3.1") { return Data(commit.utf8) }
            return Data(#"""
            [{"tag_name": "v2026.10.25", "draft": false, "prerelease": false, "published_at": "2026-10-25T00:00:00Z", "assets": []},
             {"tag_name": "code", "draft": false, "prerelease": true, "published_at": "2026-12-24T00:00:00Z", "assets": []},
             {"tag_name": "launcher-v1.3.0", "draft": false, "prerelease": true, "published_at": "2026-12-21T00:00:00Z", "assets": []},
             {"tag_name": "launcher-v1.3.1", "draft": false, "prerelease": true, "published_at": "2026-12-23T00:00:00Z", "assets": []}]
            """#.utf8)
        }
        let found = try await MacNativeConfig.newest(of: releases)
        #expect(found.version == EngineVersion(name: "1.3.1", commit: commit))
        #expect(found.python != nil)
    }
}
