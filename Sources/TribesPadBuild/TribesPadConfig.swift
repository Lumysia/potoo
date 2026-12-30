import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface

public struct TribesPadConfig: Codable, Sendable {
    public static let releases = GitHubReleases("potoo-app/tribespad")
    static let archive = "tribespad-source.tar.gz"
    static let homebrew = "/opt/homebrew"
    static let unpacking = ToolEnvironment(path: "/usr/bin:/bin")

    /// The port's source, by version.
    public var releases: [String: Download]
    /// Apps that were built on another machine, by version. The host packs these instead of building.
    public var built: [String: String]?

    public init(releases: [String: Download], built: [String: String]? = nil) {
        self.releases = releases
        self.built = built
    }

    public static func read(_ file: URL) throws(Reason) -> TribesPadConfig {
        guard let config = try StoredFile<TribesPadConfig>(file).read() else { throw Reason.notFound.with(["file": file.lastPathComponent]) }
        return config
    }

    public static func newest(of releases: GitHubReleases) async throws(Reason) -> EngineRelease {
        for release in try await releases.list() where !release.isPrerelease {
            guard let source = release.asset(archive) else { continue }
            return EngineRelease(version: EngineVersion(name: release.tag, commit: try await releases.commit(of: release)), app: source)
        }
        throw Reason.needsNewerApp
    }

    public static func released(_ versions: [EngineRelease]) -> TribesPadConfig {
        TribesPadConfig(releases: Dictionary(versions.compactMap { version in version.app.map { (version.version.commit, $0) } }) { $1 })
    }
}
