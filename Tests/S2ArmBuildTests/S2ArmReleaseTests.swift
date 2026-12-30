import EngineReleases
import EngineTools
import Foundation
import PotooInterface
import S2ArmBuild
import Testing

struct S2ArmReleaseTests {
    @Test func theNewestFinishedReleaseWithAMacAppIsTaken() async throws {
        let commit = String(repeating: "ef", count: 20)
        let releases = GitHubReleases("org/arm") { url, _ in
            if url.hasSuffix("/commits/v0.8.6") { return Data(commit.utf8) }
            return Data(#"""
            [{"tag_name": "impactor-2", "draft": false, "prerelease": true, "published_at": "2026-12-27T00:00:00Z", "assets": [{"name": "S2Arm-mac-arm64.dmg", "browser_download_url": "https://example.com/pre.dmg", "digest": "sha256:01"}]},
             {"tag_name": "v0.8.7", "draft": false, "prerelease": false, "published_at": "2026-12-26T00:00:00Z", "assets": []},
             {"tag_name": "v0.8.6", "draft": false, "prerelease": false, "published_at": "2026-12-25T00:00:00Z", "assets": [{"name": "S2Arm-mac-arm64.dmg", "browser_download_url": "https://example.com/S2Arm.dmg", "digest": "sha256:02"}]}]
            """#.utf8)
        }
        let found = try await S2ArmConfig.newest(of: releases)
        #expect(found == EngineRelease(version: EngineVersion(name: "v0.8.6", commit: commit), app: Download(url: "https://example.com/S2Arm.dmg", sha256: "sha256:02")))
    }
}
