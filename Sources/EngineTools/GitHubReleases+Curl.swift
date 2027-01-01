import EngineReleases
import Foundation
import PotooBuildHost
import PotooInterface

extension GitHubReleases {
    public init(_ repository: String) {
        self.init(repository, get: Self.curl)
    }

    public static let curl: Get = { url, kind throws(Reason) in
        let file = FileManager.default.temporaryDirectory.appending(path: "engine-release-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let status: String
        do throws(Reason) {
            status = try await NetworkStep(writes: [file]).run("/usr/bin/curl", ["--location", "--silent", "--show-error", "--connect-timeout", "20", "--max-time", "120", "--header", "Accept: \(kind)", "--output", file.path, "--write-out", "%{http_code}", url], environment: ToolEnvironment(path: "/usr/bin:/bin"))
        } catch {
            throw Reason.offline.with(["error": error.details["error"] ?? error.description])
        }
        guard status == "200" else { throw Reason.unexpected.with(["tool": "github", "status": status]) }
        do {
            return try Data(contentsOf: file)
        } catch {
            throw Reason(error)
        }
    }
}
