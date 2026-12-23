import Foundation
import PotooInterface

/// What decides a build's output on this host besides its manifest: tool versions, the engine
/// checkout's own locks. Part of the build key, so a toolchain update never reuses old output.
public struct Toolchain: Codable, Hashable, Sendable {
    public var components: [String: String]

    public init(_ components: [String: String]) {
        self.components = components
    }
}

/// One build as the engine sees it. Every source is staged at a path named by its digest.
public struct EngineJob: Sendable {
    public var manifest: BuildManifest
    public var buildKey: Digest
    /// The build folder, a clone of the nearest earlier build when there is one; the engine's
    /// own step keys decide what in it is reused.
    public var workFolder: URL
    /// Where the engine writes its output: a path that doesn't exist yet, in a folder that does.
    public var outputFolder: URL
    /// The game's packages (base, update, DLC), each a clone of the stored copy named by its digest.
    public var packageFolder: URL
    /// Code mods in the order they apply, each a clone named by its digest.
    public var codeMods: [URL]

    public init(manifest: BuildManifest, buildKey: Digest, workFolder: URL, outputFolder: URL, packageFolder: URL, codeMods: [URL]) {
        self.manifest = manifest
        self.buildKey = buildKey
        self.workFolder = workFolder
        self.outputFolder = outputFolder
        self.packageFolder = packageFolder
        self.codeMods = codeMods
    }
}

/// A file of the engine's output that becomes one chunk.
public struct EnginePart: Hashable, Sendable {
    public var role: ChunkRole
    public var variant: String?
    public var file: URL
    /// Where the chunk goes in the build's folder on a device.
    public var path: String
    /// True when the file is a folder packed by `FolderArchive`, to unpack at `path`.
    public var isArchive: Bool

    public init(role: ChunkRole, variant: String? = nil, file: URL, path: String, isArchive: Bool = false) {
        self.role = role
        self.variant = variant
        self.file = file
        self.path = path
        self.isArchive = isArchive
    }
}

/// Where the running step is, as far as the engine tells.
public struct EngineStepProgress: Hashable, Sendable {
    /// What it has counted, nil while it counts nothing.
    public var work: WorkProgress?
    /// What it is doing right now, in the engine's words.
    public var detail: String?
    public var countsBytes: Bool
    public var totalIsEstimate: Bool
    /// The time left in the step, when the engine can tell.
    public var remaining: Duration?

    public init(work: WorkProgress? = nil, detail: String? = nil, countsBytes: Bool = false, totalIsEstimate: Bool = false, remaining: Duration? = nil) {
        self.work = work
        self.detail = detail
        self.countsBytes = countsBytes
        self.totalIsEstimate = totalIsEstimate
        self.remaining = remaining
    }
}

/// What happens while an engine builds, in order.
public enum EngineBuildEvent: Sendable {
    case stepStarted(name: String, index: Int, count: Int)
    case stepProgress(EngineStepProgress)
    case stepEnded(StepOutcome)
    /// A part that is final before the build ends; it may be delivered at once.
    case partReady(EnginePart)
    case note(String)
}

/// How one step ended, as the engine reports it.
public struct StepOutcome: Codable, Hashable, Sendable {
    public var name: String
    public var ok: Bool
    /// True when the step finished without everything it makes, and the build went on.
    public var warning: Bool
    public var summary: String
    public var elapsed: Duration
    /// Whether the step reused its earlier result; nil when the engine doesn't say.
    public var reused: Bool?

    public init(name: String, ok: Bool, warning: Bool = false, summary: String, elapsed: Duration, reused: Bool? = nil) {
        self.name = name
        self.ok = ok
        self.warning = warning
        self.summary = summary
        self.elapsed = elapsed
        self.reused = reused
    }
}

/// The finished output of an engine build.
public struct EngineOutput: Sendable {
    public var gameBuild: GameBuildID
    public var parts: [EnginePart]
    /// When the signature of the code parts stops being valid; nil for unsigned output.
    public var signatureExpires: Date?

    public init(gameBuild: GameBuildID, parts: [EnginePart], signatureExpires: Date? = nil) {
        self.gameBuild = gameBuild
        self.parts = parts
        self.signatureExpires = signatureExpires
    }
}

/// A failed engine build: the step, the last lines of its log and why.
public struct EngineFailure: Error, Sendable {
    public var step: String
    public var logTail: [String]
    public var reason: Reason

    public init(step: String, logTail: [String], reason: Reason) {
        self.step = step
        self.logTail = logTail
        self.reason = reason
    }
}

/// What a source file is, as its own content says.
public struct SourceDescription: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case base, update, dlc
    }

    /// The game it belongs to.
    public var title: TitleID
    public var kind: Kind
    public var version: Int64
    /// The package's own square art, one image file per language by BCP-47 tag; nil when the
    /// engine can't read art, so the host asks again once it can.
    public var covers: [String: URL]?
    /// The version the game shows players (`1.2.0`), from the package's control data.
    public var displayVersion: String?
    /// The package's own name by BCP-47 language tag, from its control data; empty when it has none.
    public var names: [String: String]

    public init(title: TitleID, kind: Kind, version: Int64, covers: [String: URL]? = nil, displayVersion: String? = nil, names: [String: String] = [:]) {
        self.title = title
        self.kind = kind
        self.version = version
        self.covers = covers
        self.displayVersion = displayVersion
        self.names = names
    }
}

/// One engine's side of a build host: everything engine-specific the host needs.
public protocol EngineBuilder: Sendable {
    var engine: EngineID { get }

    /// The file extensions, in lower case, of the game files this engine builds from; a host
    /// looks for these in its game folders.
    var packageExtensions: Set<String> { get }

    /// Whether the app at `application` is a game made with this engine, whoever started it. The
    /// host's work waits while one runs on its Mac.
    func isGame(_ application: URL) -> Bool

    /// Fetches and lays out what the host offers to build with, so the first build doesn't have to.
    func prepare() async throws(Reason)

    /// The toolchain a build of `manifest` would use if it started now.
    func toolchain(for manifest: BuildManifest) async throws(Reason) -> Toolchain

    /// What each file is; nil for a file that is no game package (a code mod). The packages'
    /// control data (art, names, display version) is written under `control`, which the caller removes
    /// once it has taken the files.
    func describe(_ files: [URL], control: URL) async throws(Reason) -> [SourceDescription?]

    /// Writes the game's wide key art (16:9) to `file`; false when there is none to find. Throws
    /// only when the answer is unknown (no network), so the host asks again later.
    func banner(of title: TitleID, to file: URL) async throws(Reason) -> Bool

    /// The steps a build runs, as far as the engine knows them up front.
    func plannedSteps(for manifest: BuildManifest) -> [String]

    /// Builds `job`; cancelling the calling task stops the engine.
    func build(_ job: EngineJob, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EngineOutput

    /// Which parts of `artifact` a build at `commit` makes again when it starts from that build's
    /// folder; the others come out the same. Nil when the engine can't tell. Answers from what is
    /// on the host, without fetching anything.
    func remadeParts(of artifact: ArtifactManifest, at commit: String) async -> Set<ChunkRole>?

    /// Whether a finished build gets a pipeline archive per GPU architecture.
    func makesPipelines(_ artifact: ArtifactManifest) -> Bool

    /// Makes the pipeline archive for `architecture` (`DeviceInfo.gpuArchitecture`) in a clone of
    /// the finished build's folder; cancelling the calling task stops the engine.
    func buildPipelines(_ job: EngineJob, architecture: String, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EnginePart

    /// The engine's own description of a finished build for its runtime (`ArtifactManifest.engineData`).
    func engineData(for parts: [(part: EnginePart, chunk: Chunk)]) throws(Reason) -> Data
}
