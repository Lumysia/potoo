import EngineTools
import PotooInterface

extension S2ArmConfig {
    public static let releases = GitHubReleases("jhaizhou-ops/S2Arm")

    /// The commit is the tag's: the one the app names is of a repository nobody outside can see.
    public static func newest(of releases: GitHubReleases) async throws(Reason) -> EngineRelease {
        for release in try await releases.list() where !release.isPrerelease {
            guard let app = release.asset("S2Arm-mac-arm64.dmg") else { continue }
            return EngineRelease(version: EngineVersion(name: release.tag, commit: try await releases.commit(of: release)), app: app)
        }
        throw Reason.needsNewerApp
    }

    public static func released(_ versions: [EngineRelease], keys: String) -> S2ArmConfig {
        S2ArmConfig(keys: keys, releases: Dictionary(versions.compactMap { version in version.app.map { (version.version.commit, $0) } }) { $1 })
    }
}
