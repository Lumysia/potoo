import EngineReleases
import EngineTools
import Foundation
import PotooInterface

extension MacNativeConfig {
    public static let releases = GitHubReleases("ly05010419/MacNativeGames")
    private static let tag = "launcher-v"

    /// Upstream marks every release of its launcher a prerelease. What it is made from is the source
    /// at its tag, which needs a Python and makes the rest of its tools itself.
    public static func newest(of releases: GitHubReleases) async throws(Reason) -> EngineRelease {
        guard let release = try await releases.list().first(where: { $0.tag.hasPrefix(tag) }) else { throw Reason.needsNewerApp }
        let version = EngineVersion(name: String(release.tag.dropFirst(tag.count)), commit: try await releases.commit(of: release))
        return EngineRelease(version: version, python: EngineRelease.Python(version: "3.14"))
    }

    public static func released(_ versions: [EngineRelease], keys: String, root: URL, tools: HostTools) -> MacNativeConfig {
        MacNativeConfig(
            repository: root.appending(path: "macnative/repository").path,
            python: "/usr/bin/python3",
            keys: keys,
            home: tools.macNative.path,
            source: EngineSource(origin: releases.origin, engine: MacNativeBuilder.id, releases: versions, tools: tools.engines)
        )
    }
}
