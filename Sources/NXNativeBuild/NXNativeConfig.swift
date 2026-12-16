import Foundation
import PotooBuildHost
import PotooInterface

/// Where nxnative and its inputs are on this host, read from `nxnative.json` in the host's root.
public struct NXNativeConfig: Codable, Sendable {
    /// A clone of the engine repository; each engine commit is built from its own worktree of it.
    public var repository: String
    /// The engine commit this host offers in its catalog and status.
    public var engineCommit: String
    /// The Python that runs the engine's build scripts, with their packages installed.
    public var python: String
    /// The console keys file. It never leaves the host.
    public var keys: String
    /// The program search path builds run with; nothing else of the host's environment reaches them.
    public var path: String
    /// The Xcode builds use, as the path of its `Contents/Developer`; nil is the one the Mac
    /// has selected. A host that names its own keeps building the same way when the Mac's
    /// Xcode is updated under it.
    public var developerDir: String?
    /// Signs the game's code with the team's certificate; without it the code stays unsigned.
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

    /// What the engine's tools run with.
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
