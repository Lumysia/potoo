import EngineReleases
import EngineTools
import Foundation
import PotooInterface

extension NXNativeConfig {
    /// What an engine release's `engine.json` says, in the form this Potoo reads.
    private struct Manifest: Decodable {
        static let format = 1

        var format: Int
    }

    public static let releases = GitHubReleases("potoo-app/nxnative")

    /// The newest release this Potoo can build with: a release for a later Potoo has a higher format.
    public static func newest(of releases: GitHubReleases, withShadersOf current: EngineRelease? = nil) async throws(Reason) -> EngineRelease {
        for release in try await releases.list() where release.tag.hasPrefix("engine-") && !release.isPrerelease {
            guard let manifest = release.asset("engine.json") else { continue }
            let data = try await releases.contents(of: manifest)
            let found: Manifest = try GitHubReleases.decoded(data)
            guard found.format == Manifest.format else { continue }
            let newest: EngineRelease = try GitHubReleases.decoded(data)
            if current == nil || newest.shaders == current?.shaders { return newest }
        }
        if let current { return current }
        throw Reason.needsNewerApp
    }

    public static func released(_ versions: [EngineRelease], keys: String, root: URL, tools: HostTools) -> NXNativeConfig {
        NXNativeConfig(
            repository: root.appending(path: "nxnative/repository").path,
            python: "/usr/bin/python3",
            keys: keys,
            source: EngineSource(origin: releases.origin, engine: NXNativeBuilder.id, releases: versions, tools: tools.engines)
        )
    }
}
