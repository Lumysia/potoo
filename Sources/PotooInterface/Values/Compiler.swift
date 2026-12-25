import Foundation

/// The Xcode a build host compiles with, ordered oldest first.
public struct Compiler: Codable, Hashable, Sendable, Comparable {
    /// Its version as people know it, such as 27.2.
    public var version: String
    public var build: String
    /// What its Metal compiler calls itself. It is a download of its own, so it can change while
    /// the Xcode stays.
    public var metal: String

    public init(version: String, build: String, metal: String) {
        self.version = version
        self.build = build
        self.metal = metal
    }

    public static func < (one: Compiler, other: Compiler) -> Bool {
        for (mine, theirs) in [(one.version, other.version), (one.build, other.build), (one.metal, other.metal)] {
            let order = mine.compare(theirs, options: .numeric)
            if order != .orderedSame { return order == .orderedAscending }
        }
        return false
    }
}

extension EngineOffer {
    /// Whether the host would now build `installed`'s engine version with a newer compiler than
    /// `installed` was made with. False when either isn't known.
    public func hasNewerCompiler(than installed: ArtifactManifest) -> Bool {
        guard installed.engine == id, let made = installed.compiler, let now = compilers?[installed.engineCommit] else { return false }
        return made < now
    }
}
