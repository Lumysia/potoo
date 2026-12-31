import EngineReleases
import Foundation
import PotooBuildHost
import PotooInterface

/// One released version of an engine and what a build host has to get for it. A host keeps the ones
/// it uses, so it goes on with them without a network.
public struct EngineRelease: Codable, Hashable, Sendable {
    public struct Python: Codable, Hashable, Sendable {
        public var version: String
        /// Lines of a requirements file, each with the checksums it may have.
        public var packages: [String]

        public init(version: String, packages: [String] = []) {
            self.version = version
            self.packages = packages
        }
    }

    public struct Programs: Codable, Hashable, Sendable {
        public var packages: [Download]
        public var releases: [FetchedTool]
        public var libraries: [CompiledLibrary]

        public init(packages: [Download], releases: [FetchedTool] = [], libraries: [CompiledLibrary] = []) {
            self.packages = packages
            self.releases = releases
            self.libraries = libraries
        }
    }

    public var version: EngineVersion
    public var python: Python?
    public var programs: Programs?
    /// The engine itself, where it is released as an app instead of being built from its source.
    public var app: Download?
    public var shaders: String?

    public init(version: EngineVersion, python: Python? = nil, programs: Programs? = nil, app: Download? = nil, shaders: String? = nil) {
        self.version = version
        self.python = python
        self.programs = programs
        self.app = app
        self.shaders = shaders
    }

    public func toolset(for engine: EngineID, in tools: URL) -> EngineToolset? {
        python.map {
            EngineToolset(
                python: PythonEnvironment(engine: engine, version: $0.version, packages: $0.packages, tools: tools),
                programs: programs.map { EnginePrograms(engine: engine, packages: $0.packages, releases: $0.releases, libraries: $0.libraries, tools: tools) }
            )
        }
    }
}

extension [EngineRelease] {
    /// These with `newest` last, without those `isNeeded` lets go.
    public func adding(_ newest: EngineRelease, keeping isNeeded: (String) -> Bool) -> [EngineRelease] {
        filter { $0.version.commit != newest.version.commit && isNeeded($0.version.commit) } + [newest]
    }

    /// Deletes the tools of the releases of `earlier` that none of these work with.
    public func removeSpareTools(of earlier: [EngineRelease], for engine: EngineID, in tools: URL) throws(Reason) {
        let needed = compactMap { $0.toolset(for: engine, in: tools) }
        for spare in earlier.compactMap({ $0.toolset(for: engine, in: tools) }) {
            if !needed.contains(where: { $0.python == spare.python }) { try spare.python.remove() }
            if let programs = spare.programs, !needed.contains(where: { $0.programs == programs }) { try programs.remove() }
        }
    }
}
