import Foundation
import PotooBuildHost
import PotooInterface

/// A file its makers release, and what it has to be.
public struct Download: Codable, Hashable, Sendable {
    public var url: String
    public var sha256: Digest

    public init(url: String, sha256: Digest) {
        self.url = url
        self.sha256 = sha256
    }

    /// Leaves nothing at `file` unless it is the right one.
    public func fetch(to file: URL, environment: ToolEnvironment) async throws(Reason) {
        _ = try await Tool.output("/usr/bin/curl", ["--fail", "--location", "--silent", "--show-error", "--retry", "3", "--retry-all-errors", "--speed-limit", "1000", "--speed-time", "60", "--output", file.path, url], environment: environment)
        guard try Digest.sha256(ofFile: file) == sha256 else {
            try FileCloner.remove(file)
            throw Reason.damagedFile.with(["file": URL(string: url)?.lastPathComponent ?? url])
        }
    }
}
