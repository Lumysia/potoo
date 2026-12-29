import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface

public struct NXNativeConfig: Codable, Sendable {
    public var repository: String
    public var python: String
    public var keys: String
    public var path: String
    public var source: EngineSource?

    public init(repository: String, python: String, keys: String, path: String = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin", source: EngineSource? = nil) {
        self.repository = repository
        self.python = python
        self.keys = keys
        self.path = path
        self.source = source
    }

    func environment(with developer: String? = nil) -> ToolEnvironment {
        let environment = ToolEnvironment(path: path, variables: developer.map { ["DEVELOPER_DIR": $0] } ?? [:])
        return source?.programs?.adding(to: environment) ?? environment
    }

    public static func read(_ file: URL) throws(Reason) -> NXNativeConfig {
        guard let config = try StoredFile<NXNativeConfig>(file).read() else { throw Reason.notFound.with(["file": file.lastPathComponent]) }
        return config
    }
}
