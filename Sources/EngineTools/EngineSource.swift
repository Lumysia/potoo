import Foundation
import PotooBuildHost
import PotooInterface

public struct EngineSource: Hashable, Sendable {
    public var origin: String
    private let newest: EngineToolset
    private let toolsets: [String: EngineToolset]

    public init(origin: String, toolset: EngineToolset, others: [String: EngineToolset] = [:]) {
        self.origin = origin
        newest = toolset
        toolsets = others
    }

    /// Nil without a release that names a Python.
    public init?(origin: String, engine: EngineID, releases: [EngineRelease], tools: URL) {
        let toolsets = releases.compactMap { release in release.toolset(for: engine, in: tools).map { (release.version.commit, $0) } }
        guard let newest = toolsets.last else { return nil }
        self.init(origin: origin, toolset: newest.1, others: Dictionary(toolsets) { $1 })
    }

    /// A commit no release names, such as one that is being tried, takes the newest release's.
    public func toolset(at commit: String) -> EngineToolset { toolsets[commit] ?? newest }

    func prepare(_ commit: String, _ repository: URL, environment: ToolEnvironment) async throws(Reason) {
        try await toolset(at: commit).prepare(environment)
        guard !FileManager.default.fileExists(atPath: repository.path) else { return }
        let cloning = repository.deletingLastPathComponent().appending(path: "\(repository.lastPathComponent).cloning", directoryHint: .isDirectory)
        try FileCloner.remove(cloning)
        try FileManager.default.createDirectory(at: repository.deletingLastPathComponent(), withIntermediateDirectories: true, reason: "engine")
        _ = try await Tool.output("/usr/bin/git", EngineCheckouts.givingUpOnASilentServer + ["clone", "--quiet", "--no-checkout", "--filter=blob:none", "--origin", "origin", origin, cloning.path], environment: environment)
        try FileCloner.move(cloning, to: repository)
    }
}
