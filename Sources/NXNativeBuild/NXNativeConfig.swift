import Foundation
import PotooBuildHost
import PotooInterface

public struct NXNativeConfig: Codable, Sendable {
    public var repository: String
    public var python: String
    /// It never leaves the host.
    public var keys: String
    public var path: String
    public var developerDir: String?

    public init(repository: String, python: String, keys: String, path: String = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin", developerDir: String? = nil) {
        self.repository = repository
        self.python = python
        self.keys = keys
        self.path = path
        self.developerDir = developerDir
    }

    public var environment: ToolEnvironment {
        ToolEnvironment(path: path, variables: developerDir.map { ["DEVELOPER_DIR": $0] } ?? [:])
    }

    public static func read(_ file: URL) throws(Reason) -> NXNativeConfig {
        guard let config = try StoredFile<NXNativeConfig>(file).read() else { throw Reason.notFound.with(["file": file.lastPathComponent]) }
        return config
    }
}
