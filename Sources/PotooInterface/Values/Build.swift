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
    /// DLC as a set, always kept sorted and unique so equal choices give equal bytes.
    public var dlc: [Digest] {
        didSet { dlc = Self.canonical(dlc) }
    }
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
        self.dlc = Self.canonical(dlc)
        self.codeMods = codeMods
        self.options = options
    }

    private enum CodingKeys: String, CodingKey {
        case title, engine, engineCommit, target, base, update, dlc, codeMods, options
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            title: try container.decode(TitleID.self, forKey: .title),
            engine: try container.decode(EngineID.self, forKey: .engine),
            engineCommit: try container.decode(String.self, forKey: .engineCommit),
            target: try container.decode(BuildTarget.self, forKey: .target),
            base: try container.decode(Digest.self, forKey: .base),
            update: try container.decodeIfPresent(Digest.self, forKey: .update),
            dlc: try container.decode([Digest].self, forKey: .dlc),
            codeMods: try container.decode([Digest].self, forKey: .codeMods),
            options: try container.decode([SettingID: SettingValue].self, forKey: .options)
        )
    }

    private static func canonical(_ dlc: [Digest]) -> [Digest] {
        Array(Set(dlc)).sorted()
    }

    /// The bytes to hash for the manifest's identity; equal manifests give equal bytes.
    public func canonicalBytes() throws(Reason) -> Data {
        try Wire.encode(self)
    }
}

public enum ChunkRoleTag: IdentifierTag {}

/// What a chunk of build output is for.
public typealias ChunkRole = Identifier<ChunkRoleTag>

extension Identifier where Tag == ChunkRoleTag {
    /// The game code as built (a framework on iOS, a program on Mac); each device signs its own copy.
    public static let code: ChunkRole = "code"
    public static let shaderLibrary: ChunkRole = "shader-library"
    /// A pipeline archive for one GPU architecture, named in `Chunk.variant`. It comes after the
    /// build (`PipelineReady`), never in the artifact.
    public static let pipelines: ChunkRole = "pipelines"
    /// The game data image, the same on every platform and engine version.
    public static let gameData: ChunkRole = "game-data"
    public static let dlc: ChunkRole = "dlc"
    /// Recommended settings; updated without a rebuild.
    public static let rules: ChunkRole = "rules"
}

/// One downloadable piece of a build.
public struct Chunk: Codable, Hashable, Sendable {
    public var role: ChunkRole
    /// The Burrow file id of the chunk.
    public var digest: Digest
    public var size: Int64
    /// Which device variant the chunk is for, such as a GPU architecture; nil when it fits all.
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
    /// The engine's own manifest format, opaque to everything but its runtime.
    public var engineData: Data
    /// The version of the wire format the engine's rooms speak (local wireless, LAN); engines
    /// that don't state one leave it nil, and builds without one only play with each other.
    public var roomProtocol: Int?
    /// What it was compiled with; nil when the host didn't say.
    public var compiler: Compiler?

    public init(engine: EngineID, engineCommit: String, title: TitleID, gameBuild: GameBuildID, buildKey: Digest, chunks: [Chunk], engineData: Data = Data(), roomProtocol: Int? = nil, compiler: Compiler? = nil) {
        self.engine = engine
        self.engineCommit = engineCommit
        self.title = title
        self.gameBuild = gameBuild
        self.buildKey = buildKey
        self.chunks = chunks
        self.engineData = engineData
        self.roomProtocol = roomProtocol
        self.compiler = compiler
    }

    /// The chunks a device needs: those without a variant and those for its GPU family.
    public func chunks(for device: DeviceInfo) -> [Chunk] {
        chunks.filter { $0.variant == nil || $0.variant == device.gpuArchitecture }
    }
}

/// The game files a build was made of, as its host named them when the device asked for it, so
/// what is installed can be told without the host.
public struct BuildContents: Codable, Hashable, Sendable {
    /// The update it plays; nil for the game as it was first released.
    public var update: Digest?
    /// That version as the host listed it; nil when it listed none for those files.
    public var version: HostGame.Version?
    public var addOns: [HostGame.Content]

    public init(update: Digest?, version: HostGame.Version?, addOns: [HostGame.Content]) {
        self.update = update
        self.version = version
        self.addOns = addOns
    }

    /// What `game` names of the files `choice` plays.
    public init(of choice: PlayChoice, in game: HostGame?) {
        self.init(
            update: choice.update,
            version: game?.versions.first { $0.update == choice.update },
            addOns: game?.dlc.filter { choice.dlc.contains($0.digest) } ?? []
        )
    }
}

/// A build placed on this device, ready for the engine runtime.
/// Paths are valid for this run only: an iOS app's container moves with every app update, so
/// the installer rebuilds them at each launch and never stores them.
public struct InstalledBuild: Hashable, Sendable {
    public var request: BuildRequestID
    public var artifact: ArtifactManifest
    /// Where each chunk lives, by digest; read-only, on the same volume as `folder`.
    public var files: [Digest: URL]
    /// The folder the engine runtime laid the chunks out in, as it loads them (a framework
    /// bundle, say); the installer owns its placement and deletion.
    public var folder: URL
    /// Chunks that joined the build after the host made it (its pipeline archive for this
    /// device's GPU), which the artifact doesn't list; their files are in `files` too.
    public var joined: [Chunk]
    /// Nil for a build installed before its contents were kept.
    public var contents: BuildContents?

    public init(request: BuildRequestID, artifact: ArtifactManifest, files: [Digest: URL], folder: URL, joined: [Chunk] = [], contents: BuildContents? = nil) {
        self.request = request
        self.artifact = artifact
        self.files = files
        self.folder = folder
        self.joined = joined
        self.contents = contents
    }

    public var title: TitleID { artifact.title }
    public var engine: EngineID { artifact.engine }

    /// What another seat's build must match to play together with this one.
    public func compatibility(gameplayMods: Digest?, sharedPlay: SharedPlay?) -> RoomCompatibility {
        RoomCompatibility(gameBuild: artifact.gameBuild, gameplayMods: gameplayMods, roomProtocol: artifact.roomProtocol, sharedPlay: sharedPlay)
    }
}

/// Bytes moved for a download: what was found locally and reused, and what must still come over the network.
public struct TransferProgress: Codable, Hashable, Sendable {
    public var reused: Int64
    public var downloaded: Int64
    public var toDownload: Int64
    /// Why the transfer isn't moving now, and since when; nil while it moves.
    public var waiting: TransferWait?
    /// Bytes arriving per second lately; nil while it waits or has been watched too briefly.
    public var bytesPerSecond: Int64?
    /// Bytes held from the start of the file without a gap, where another source can take over
    /// without leaving a hole.
    public var heldFromStart: Int64

    public init(reused: Int64 = 0, downloaded: Int64 = 0, toDownload: Int64, waiting: TransferWait? = nil, bytesPerSecond: Int64? = nil, heldFromStart: Int64 = 0) {
        self.reused = reused
        self.downloaded = downloaded
        self.toDownload = toDownload
        self.waiting = waiting
        self.bytesPerSecond = bytesPerSecond
        self.heldFromStart = heldFromStart
    }

    public var fraction: Double? {
        toDownload > 0 ? Double(downloaded) / Double(toDownload) : nil
    }

    public var remaining: Int64 { max(toDownload - downloaded, 0) }

    /// How long the rest takes at the recent rate; nil while nothing moves or the rate is unknown.
    public var timeLeft: Duration? {
        guard let bytesPerSecond, bytesPerSecond > 0 else { return nil }
        return .seconds((remaining + bytesPerSecond - 1) / bytesPerSecond)
    }

    /// How long a transfer waits for a direct path before the player is offered the relay.
    public static let relayOfferDelay: TimeInterval = 120
    /// What a public relay lets one connection send, for telling the player how long the rest
    /// would take through one.
    public static let relayBytesPerSecond: Int64 = 64_000

    /// Whether the player should be offered to download the rest through a relay at `now`.
    public func offersRelay(at now: Date) -> Bool {
        guard let waiting, waiting.kind == .directPath else { return false }
        return now.timeIntervalSince(waiting.since) >= Self.relayOfferDelay
    }

    /// The bytes still to download and roughly how long they'd take through a relay.
    public var relayEstimate: (bytes: Int64, duration: Duration) {
        (remaining, .seconds(remaining / Self.relayBytesPerSecond))
    }
}

/// A transfer that stopped moving without failing, and since when. It goes on by itself once
/// what it waits for changes.
public struct TransferWait: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        /// No source has the file within reach: the build host is offline, unreachable or no
        /// longer offers it.
        case source = "source"
        /// Sources are reachable only through a relay, which big files don't use until the
        /// player allows it.
        case directPath = "direct-path"
    }

    public var kind: Kind
    public var since: Date

    public init(_ kind: Kind, since: Date) {
        self.kind = kind
        self.since = since
    }

    /// The wait after a transfer reports `kind` (nil once it moves), keeping the start of a wait
    /// that goes on.
    public func continued(as kind: Kind?, at now: Date) -> TransferWait? {
        kind.map { $0 == self.kind ? self : TransferWait($0, since: now) }
    }
}

/// Where a game stands on this device. The installed build and a preparation in progress are
/// separate: preparing an update, or failing to, never touches the build that launches.
public struct InstallState: Hashable, Sendable {
    /// A new build on its way, from request to the atomic switch.
    public enum Preparation: Hashable, Sendable {
        /// Where the build stands, nil until the host says; `paused` is why the host holds the build back; nil while it works on it or hasn't said.
        case building(BuildStanding?, paused: Reason? = nil)
        case downloadable
        case downloading(TransferProgress)
        /// Verifying the chunks and laying them out for the engine, with the code signed for this device.
        case placing
        /// The preparation stopped; the installed build, if any, is untouched.
        case failed(Reason)

        /// Whether work on the game is going on, as opposed to a preparation that stopped and
        /// waits for a retry.
        public var isWorking: Bool {
            if case .failed = self { false } else { true }
        }

        /// Whether this device is working on it right now, as opposed to waiting for a build or for
        /// a source to come back.
        public var isMoving: Bool {
            switch self {
            case .downloading(let progress): progress.waiting == nil
            case .placing: true
            case .building, .downloadable, .failed: false
            }
        }

        /// Whether `other` is the same step, only further along or held up: progress on it, not a
        /// change of what is going on. A failure is never progress on another.
        public func isSameStep(as other: Preparation) -> Bool {
            switch (self, other) {
            case (.building, .building), (.downloadable, .downloadable), (.downloading, .downloading), (.placing, .placing): true
            default: false
            }
        }

        /// Whether the player can stop it: not once the downloaded build is being laid out.
        public var canStop: Bool {
            if case .placing = self { false } else { isWorking }
        }
    }

    public var title: TitleID
    /// The build a launch uses.
    public var current: InstalledBuild?
    /// True until `current` first reaches its first frame; only then is the game "playable".
    public var awaitingFirstLaunch: Bool
    /// The previous build, kept until `current` first reaches its first frame.
    public var fallback: InstalledBuild?
    public var preparation: Preparation?
    /// Roughly how many bytes `preparation` downloads once its build is made; nil when the host
    /// couldn't tell.
    public var expectedDownload: Int64?
    /// Why `current` can't launch even though it is installed: the engine or the app's interface
    /// moved on (needs an update) or the device isn't new enough (incompatible).
    public var blocked: Reason?
    /// Set when the game's host now builds with another engine commit than `current` was made
    /// with and no new build is on its way: `Installer.prepare` gets it, while `current` stays
    /// playable until the new one is in.
    public var update: GameUpdate?

    public init(title: TitleID, current: InstalledBuild? = nil, awaitingFirstLaunch: Bool = false, fallback: InstalledBuild? = nil, preparation: Preparation? = nil, expectedDownload: Int64? = nil, blocked: Reason? = nil, update: GameUpdate? = nil) {
        self.update = update
        self.title = title
        self.current = current
        self.awaitingFirstLaunch = awaitingFirstLaunch
        self.fallback = fallback
        self.preparation = preparation
        self.expectedDownload = expectedDownload
        self.blocked = blocked
    }

    /// Whether the installed build can launch, and why not.
    public var launch: Availability {
        guard current != nil else { return .unavailable(.notInstalled) }
        if let blocked { return .unavailable(blocked) }
        return .available
    }
}
