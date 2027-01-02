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
        public var sizes: PythonEnvironment.Sizes?

        public init(version: String, packages: [String] = [], sizes: PythonEnvironment.Sizes? = nil) {
            self.version = version
            self.packages = packages
            self.sizes = sizes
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

    /// What the engine's own files weigh as Git sends them.
    public struct Source: Codable, Hashable, Sendable {
        public var files: Int
        public var bytes: Int64
        /// The largest, by their names in Git.
        public var large: [String: Int64]

        public init(files: Int, bytes: Int64, large: [String: Int64] = [:]) {
            self.files = files
            self.bytes = bytes
            self.large = large
        }

        /// Close for a few files and exact for all: the small ones count as much as the average of them.
        func weight(of names: some Collection<String>) -> Int64 {
            let known = names.compactMap { large[$0] }, others = Int64(max(files - large.count, 1))
            return known.reduce(0, +) + (bytes - large.values.reduce(0, +)) * Int64(names.count - known.count) / others
        }
    }

    public var version: EngineVersion
    public var python: Python?
    public var programs: Programs?
    public var source: Source?
    /// The engine itself, where it is released as an app instead of being built from its source.
    public var app: Download?
    public var shaders: String?

    public init(version: EngineVersion, python: Python? = nil, programs: Programs? = nil, source: Source? = nil, app: Download? = nil, shaders: String? = nil) {
        self.version = version
        self.python = python
        self.programs = programs
        self.source = source
        self.app = app
        self.shaders = shaders
    }

    public func toolset(for engine: EngineID, in tools: URL) -> EngineToolset? {
        python.map {
            EngineToolset(
                python: PythonEnvironment(engine: engine, version: $0.version, packages: $0.packages, sizes: $0.sizes, tools: tools),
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
