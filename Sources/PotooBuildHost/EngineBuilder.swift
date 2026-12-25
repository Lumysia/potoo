import Foundation
import PotooInterface

public struct Toolchain: Hashable, Sendable {
    /// What a build key is made from.
    public var components: [String: String]
    public var compiler: Compiler?
    /// The developer folder every tool of the build runs with.
    public var developer: String?

    public init(_ components: [String: String], compiler: Compiler? = nil, developer: String? = nil) {
        self.components = components
        self.compiler = compiler
        self.developer = developer
    }
}

/// A finished build of the same engine and platform, whose parts devices may already have.
public struct EarlierBuild: Hashable, Sendable {
    public var engineData: Data
    public var files: [Digest: URL]

    public init(engineData: Data, files: [Digest: URL]) {
        self.engineData = engineData
        self.files = files
    }
}

public struct EngineJob: Sendable {
    public var manifest: BuildManifest
    public var buildKey: Digest
    public var workFolder: URL
    /// A path that doesn't exist yet, in a folder that does.
    public var outputFolder: URL
    public var packageFolder: URL
    public var codeMods: [URL]
    /// This game's first, each game's newest first.
    public var earlier: [EarlierBuild]
    /// The one its key names, whatever is installed meanwhile.
    public var toolchain: Toolchain

    public init(manifest: BuildManifest, buildKey: Digest, workFolder: URL, outputFolder: URL, packageFolder: URL, codeMods: [URL], earlier: [EarlierBuild] = [], toolchain: Toolchain = Toolchain([:])) {
        self.manifest = manifest
        self.buildKey = buildKey
        self.workFolder = workFolder
        self.outputFolder = outputFolder
        self.packageFolder = packageFolder
        self.codeMods = codeMods
        self.earlier = earlier
        self.toolchain = toolchain
    }
}

public struct EnginePart: Hashable, Sendable {
    public var role: ChunkRole
    public var variant: String?
    public var file: URL
    public var path: String
    public var isArchive: Bool

    public init(role: ChunkRole, variant: String? = nil, file: URL, path: String, isArchive: Bool = false) {
        self.role = role
        self.variant = variant
        self.file = file
        self.path = path
        self.isArchive = isArchive
    }
}

public struct EngineStepProgress: Hashable, Sendable {
    public var work: WorkProgress?
    public var detail: String?
    public var countsBytes: Bool
    public var totalIsEstimate: Bool
    public var remaining: Duration?

    public init(work: WorkProgress? = nil, detail: String? = nil, countsBytes: Bool = false, totalIsEstimate: Bool = false, remaining: Duration? = nil) {
        self.work = work
        self.detail = detail
        self.countsBytes = countsBytes
        self.totalIsEstimate = totalIsEstimate
        self.remaining = remaining
    }
}

public enum EngineBuildEvent: Hashable, Sendable {
    /// `share` is the part of the whole build the step takes, 0 to 1; without it every step counts
    /// the same.
    case stepStarted(name: String, index: Int, count: Int, share: ClosedRange<Double>? = nil)
    case stepProgress(EngineStepProgress)
    case stepEnded(StepOutcome)
    case note(String)
}

public struct StepOutcome: Codable, Hashable, Sendable {
    public var name: String
    public var ok: Bool
    public var warning: Bool
    public var summary: String
    public var elapsed: Duration
    /// Nil when the engine doesn't say.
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

public struct EngineOutput: Sendable {
    public var gameBuild: GameBuildID
    public var parts: [EnginePart]

    public init(gameBuild: GameBuildID, parts: [EnginePart]) {
        self.gameBuild = gameBuild
        self.parts = parts
    }
}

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

public struct SourceDescription: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case base, update, dlc
    }

    public var title: TitleID
    public var kind: Kind
    public var version: Int64
    /// Nil when the engine can't read art, so the host asks again once it can.
    public var covers: [String: URL]?
    public var displayVersion: String?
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

public protocol EngineBuilder: Sendable {
    var traits: EngineTraits { get }

    var packageExtensions: Set<String> { get }

    /// Whether Potoo runs the engine as its makers release it, so its versions are named as theirs.
    var isUnmodified: Bool { get }

    func isGame(_ application: URL) -> Bool

    /// The devices the engine at `commit` builds this version of a game it reads for.
    func devices(for title: TitleID, version: Int64, at commit: String) -> [DeviceClass]

    /// Whether the engine at `commit` is on this machine, so building with it needs nothing fetched.
    func isReady(_ commit: String) -> Bool

    func prepare(_ commit: String) async throws(Reason)

    func toolchain(for manifest: BuildManifest) async throws(Reason) -> Toolchain

    /// What the engine at `commit`, which is ready, compiles with here: the newest installed compiler
    /// it was tested with, or else the newest it takes. Nil when it has no compiler to choose.
    func compiler(at commit: String) async throws(Reason) -> Compiler?

    func describe(_ files: [URL], at commit: String, control: URL) async throws(Reason) -> [SourceDescription?]

    /// False when there is none to find; throws only when the answer is unknown, so the host asks
    /// again later.
    func banner(of title: TitleID, to file: URL) async throws(Reason) -> Bool

    func build(_ job: EngineJob, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EngineOutput

    /// The parts of the build `commit` makes after `artifact`, one made again with the size it is
    /// likely to have. Nil when the engine can't tell. Answers without fetching anything.
    func nextParts(after artifact: ArtifactManifest, at commit: String) async -> [NextBuild.Part]?

    func makesPipelines(_ artifact: ArtifactManifest) -> Bool

    func buildPipelines(_ job: EngineJob, architecture: String, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EnginePart

    func engineData(for parts: [(part: EnginePart, chunk: Chunk)]) throws(Reason) -> Data
}

extension EngineBuilder {
    public var isUnmodified: Bool { false }

    public func devices(for title: TitleID, version: Int64, at commit: String) -> [DeviceClass] {
        traits.targets.map(\.device)
    }
}
