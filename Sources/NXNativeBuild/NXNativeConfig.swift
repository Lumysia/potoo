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
    /// Signs the game's code with the team's certificate; without it the code stays unsigned.
    public var signer: CodeSigner?

    public init(repository: String, engineCommit: String, python: String, keys: String, path: String = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin", signer: CodeSigner? = nil) {
        self.repository = repository
        self.engineCommit = engineCommit
        self.python = python
        self.keys = keys
        self.path = path
        self.signer = signer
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
