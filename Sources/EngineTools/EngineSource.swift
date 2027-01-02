import Foundation
import PotooBuildHost
import PotooInterface

public struct EngineSource: Hashable, Sendable {
    public var origin: String
    private let newest: EngineToolset
    private let toolsets: [String: EngineToolset]
    let files: [String: EngineRelease.Source]

    public init(origin: String, toolset: EngineToolset, others: [String: EngineToolset] = [:], files: [String: EngineRelease.Source] = [:]) {
        self.origin = origin
        newest = toolset
        toolsets = others
        self.files = files
    }

    /// Nil without a release that names a Python.
    public init?(origin: String, engine: EngineID, releases: [EngineRelease], tools: URL) {
        let toolsets = releases.compactMap { release in release.toolset(for: engine, in: tools).map { (release.version.commit, $0) } }
        guard let newest = toolsets.last else { return nil }
        self.init(origin: origin, toolset: newest.1, others: Dictionary(toolsets) { $1 }, files: Dictionary(releases.compactMap { release in release.source.map { (release.version.commit, $0) } }) { $1 })
    }

    /// A commit no release names, such as one that is being tried, takes the newest release's.
    public func toolset(at commit: String) -> EngineToolset { toolsets[commit] ?? newest }

    func prepare(_ commit: String, _ repository: EngineRepository) async throws(Reason) {
        try await repository.take(commit, from: origin)
        let toolset = toolset(at: commit)
        var left: Int64?
        if let files = files[commit] { left = files.weight(of: try await repository.missing(of: commit)) }
        await EngineFetch.report?(.begins([toolset.left, left].sum))
        try await toolset.prepare(repository.environment)
    }
}
