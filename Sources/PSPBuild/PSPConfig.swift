import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface

public struct PSPConfig: Codable, Sendable {
    public static let releases = GitHubReleases("potoo-app/psp-engine")
    static let archive = "potoo-ppsspp.tar.gz"
    static let environment = ToolEnvironment(path: "/usr/bin:/bin")

    public var releases: [String: Download]

    public init(releases: [String: Download]) {
        self.releases = releases
    }

    public static func read(_ file: URL) throws(Reason) -> PSPConfig {
        guard let config = try StoredFile<PSPConfig>(file).read() else { throw Reason.notFound.with(["file": file.lastPathComponent]) }
        return config
    }

    public static func newest(of releases: GitHubReleases) async throws(Reason) -> EngineRelease {
        for release in try await releases.list() where !release.isPrerelease {
            guard let archive = release.asset(archive) else { continue }
            return EngineRelease(version: EngineVersion(name: release.tag, commit: try await releases.commit(of: release)), app: archive)
        }
        throw Reason.needsNewerApp
    }

    public static func released(_ versions: [EngineRelease]) -> PSPConfig {
        PSPConfig(releases: Dictionary(versions.compactMap { version in version.app.map { (version.version.commit, $0) } }) { $1 })
    }
}

/// One release of the engine, unpacked.
struct PSPRelease {
    let folder: URL

    var reader: PSPReader { PSPReader(program: folder.appending(path: "host/potoo-reader")) }
    var framework: URL { folder.appending(path: "ios/PPSSPP.framework", directoryHint: .isDirectory) }
    var app: URL { folder.appending(path: "mac/PPSSPP.app", directoryHint: .isDirectory) }
    var assets: URL { folder.appending(path: "assets", directoryHint: .isDirectory) }

    static let unpacking: ReleasedEngines.Unpack = { archive, folder throws(Reason) in
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, reason: "engine")
        _ = try await Tool.output("/usr/bin/env", ["tar", "-xzf", archive.path, "-C", folder.path], environment: PSPConfig.environment)
    }
}
