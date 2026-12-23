import Foundation
import PotooBuildHost
import PotooInterface

public struct NXNativeConfig: Codable, Sendable {
    public var repository: String
    public var engineCommit: String
    public var python: String
    /// It never leaves the host.
    public var keys: String
    public var path: String
    public var developerDir: String?
    public var signer: CodeSigner?

    public init(repository: String, engineCommit: String, python: String, keys: String, path: String = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin", developerDir: String? = nil, signer: CodeSigner? = nil) {
        self.repository = repository
        self.engineCommit = engineCommit
        self.python = python
        self.keys = keys
        self.path = path
        self.developerDir = developerDir
        self.signer = signer
    }

    public var environment: ToolEnvironment {
        ToolEnvironment(path: path, variables: developerDir.map { ["DEVELOPER_DIR": $0] } ?? [:])
    }

    public static func load(from root: URL) throws(Reason) -> NXNativeConfig {
        let file = root.appending(path: "nxnative.json")
        guard let data = try? Data(contentsOf: file) else { throw Reason.notFound.with(["file": file.path]) }
        do {
            return try JSONDecoder().decode(NXNativeConfig.self, from: data)
        } catch {
            throw Reason.malformed.with(["file": file.path, "error": String(describing: error)])
        }
    }
}
