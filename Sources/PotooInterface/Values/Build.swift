import Foundation

/// Everything that decides a build's output, and nothing else; its canonical bytes are the
/// identity of the build. Resource mods, cheats, settings and saves are not in it: they apply
/// at launch and never need a rebuild.
public struct BuildManifest: Codable, Hashable, Sendable {
    public var title: TitleID
    public var engine: EngineID
    /// The engine commit the build service must use.
    public var engineCommit: String
    public var target: BuildTarget
    /// Content digests of the game's sources as imported on the host.
    public var base: Digest
    public var update: Digest?
    public var dlc: [Digest]
    /// Code mods in the order they apply, as the files' digests.
    public var codeMods: [Digest]
    /// Settings delivered to the build (registered with `SettingDelivery.build`).
    public var options: [SettingID: SettingValue]

    public init(title: TitleID, engine: EngineID, engineCommit: String, target: BuildTarget, base: Digest, update: Digest? = nil, dlc: [Digest] = [], codeMods: [Digest] = [], options: [SettingID: SettingValue] = [:]) {
        self.title = title
        self.engine = engine
        self.engineCommit = engineCommit
        self.target = target
        self.base = base
        self.update = update
        self.dlc = Array(Set(dlc)).sorted()
        self.codeMods = codeMods
        self.options = options
    }

    /// The bytes to hash for the manifest's identity; equal manifests give equal bytes.
    public func canonicalBytes() throws(Reason) -> Data {
        try Wire.encode(self)
    }
}

public enum ChunkRoleTag {}

/// What a chunk of build output is for.
public typealias ChunkRole = Identifier<ChunkRoleTag>

extension Identifier where Tag == ChunkRoleTag {
    /// The signed game code (a framework on iOS, a program on Mac).
    public static let code: ChunkRole = "code"
    public static let shaderLibrary: ChunkRole = "shader-library"
    /// A pipeline archive for one GPU family, named in `Chunk.variant`.
    public static let pipelines: ChunkRole = "pipelines"
    /// The game data image, the same on every platform and engine version.
    public static let gameData: ChunkRole = "game-data"
    public static let dlc: ChunkRole = "dlc"
    /// Achievement rules and recommended settings; updated without a rebuild.
    public static let rules: ChunkRole = "rules"
}

/// One downloadable piece of a build.
public struct Chunk: Codable, Hashable, Sendable {
    public var role: ChunkRole
    /// The Burrow file id of the chunk.
    public var digest: Digest
    public var size: Int64
    /// Which device variant the chunk is for, such as a GPU family; nil when it fits all.
    public var variant: String?

    public init(role: ChunkRole, digest: Digest, size: Int64, variant: String? = nil) {
        self.role = role
        self.digest = digest
        self.size = size
        self.variant = variant
    }
}

/// The result of a build: its chunks plus a body only the engine that made it reads.
public struct ArtifactManifest: Codable, Hashable, Sendable {
    public var engine: EngineID
    public var engineCommit: String
    public var title: TitleID
    public var gameBuild: GameBuildID
    /// The digest of the final build key the host froze (manifest, toolchain, capture results).
    public var buildKey: Digest
    public var chunks: [Chunk]
    /// When the code signature stops being valid.
    public var signatureExpires: Date?
    /// The engine's own manifest format, opaque to everything but its runtime.
    public var engineData: Data

    public init(engine: EngineID, engineCommit: String, title: TitleID, gameBuild: GameBuildID, buildKey: Digest, chunks: [Chunk], signatureExpires: Date? = nil, engineData: Data = Data()) {
        self.engine = engine
        self.engineCommit = engineCommit
        self.title = title
        self.gameBuild = gameBuild
        self.buildKey = buildKey
        self.chunks = chunks
        self.signatureExpires = signatureExpires
        self.engineData = engineData
    }

    /// The chunks a device needs: those without a variant and those for its GPU family.
    public func chunks(for device: DeviceInfo) -> [Chunk] {
        chunks.filter { $0.variant == nil || $0.variant == device.gpuFamily }
    }

    public func totalSize(for device: DeviceInfo) -> Int64 {
        chunks(for: device).reduce(0) { $0 + $1.size }
    }
}

/// A build placed on this device, ready for the engine runtime.
public struct InstalledBuild: Codable, Hashable, Sendable {
    public var request: BuildRequestID
    public var artifact: ArtifactManifest
    /// Where each chunk lives, by digest.
    public var files: [Digest: URL]

    public init(request: BuildRequestID, artifact: ArtifactManifest, files: [Digest: URL]) {
        self.request = request
        self.artifact = artifact
        self.files = files
    }

    public var title: TitleID { artifact.title }
    public var engine: EngineID { artifact.engine }

    /// What another seat's build must match to play together with this one.
    public func compatibility(gameplayMods: Digest?) -> RoomCompatibility {
        RoomCompatibility(engineCommit: artifact.engineCommit, gameBuild: artifact.gameBuild, gameplayMods: gameplayMods)
    }
}

/// Where a game stands on this device.
public struct InstallState: Hashable, Sendable {
    public enum Phase: Hashable, Sendable {
        case notPrepared
        case building(BuildProgress?)
        case downloadable
        case downloading(WorkProgress)
        case awaitingSignature
        /// Installed; becomes playable after the first launch reaches its first frame.
        case installedAwaitingFirstLaunch
        case playable
        /// The engine or the app's interface version moved on; the build must be prepared again.
        case updateNeeded(Reason)
        case incompatible(Reason)
        case failed(Reason)
    }

    public var title: TitleID
    public var phase: Phase
    /// The build a launch uses.
    public var current: InstalledBuild?
    /// The previous build, kept until `current` first reaches its first frame.
    public var fallback: InstalledBuild?

    public init(title: TitleID, phase: Phase = .notPrepared, current: InstalledBuild? = nil, fallback: InstalledBuild? = nil) {
        self.title = title
        self.phase = phase
        self.current = current
        self.fallback = fallback
    }
}
