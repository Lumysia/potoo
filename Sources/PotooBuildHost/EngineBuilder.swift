import Foundation
import PotooInterface

public struct Toolchain: Hashable, Sendable {
    public var components: [String: String]
    public var compiler: Compiler?
    public var developer: String?

    public init(_ components: [String: String], compiler: Compiler? = nil, developer: String? = nil) {
        self.components = components
        self.compiler = compiler
        self.developer = developer
    }
}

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
    public var outputFolder: URL
    public var packageFolder: URL
    public var codeMods: [URL]
    /// The game's art from its shop listing, when its files carry none.
    public var cover: URL?
    public var earlier: [EarlierBuild]
    public var toolchain: Toolchain

    public init(manifest: BuildManifest, buildKey: Digest, workFolder: URL, outputFolder: URL, packageFolder: URL, codeMods: [URL], cover: URL? = nil, earlier: [EarlierBuild] = [], toolchain: Toolchain = Toolchain([:])) {
        self.manifest = manifest
        self.buildKey = buildKey
        self.workFolder = workFolder
        self.outputFolder = outputFolder
        self.packageFolder = packageFolder
        self.codeMods = codeMods
        self.cover = cover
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
    /// How much of the work came from the engine's cache, which is no pace.
    public var reused: Int64
    public var detail: String?
    public var countsBytes: Bool
    public var unit: String?
    public var totalIsEstimate: Bool

    public init(work: WorkProgress? = nil, reused: Int64 = 0, detail: String? = nil, countsBytes: Bool = false, unit: String? = nil, totalIsEstimate: Bool = false) {
        self.work = work
        self.reused = reused
        self.detail = detail
        self.countsBytes = countsBytes
        self.unit = unit
        self.totalIsEstimate = totalIsEstimate
    }
}

public enum EngineBuildEvent: Hashable, Sendable {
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
    /// Wide key art the package itself carries.
    public var banner: URL?
    public var displayVersion: String?
    public var names: [String: String]
    /// Its update holds only what changed since the version below it, so a build needs every
    /// version down to the base game.
    public var isLayered: Bool

    public init(title: TitleID, kind: Kind, version: Int64, covers: [String: URL]? = nil, banner: URL? = nil, displayVersion: String? = nil, names: [String: String] = [:], isLayered: Bool = false) {
        self.title = title
        self.kind = kind
        self.version = version
        self.covers = covers
        self.banner = banner
        self.displayVersion = displayVersion
        self.names = names
        self.isLayered = isLayered
    }
}

public protocol EngineBuilder: Sendable {
    var traits: EngineTraits { get }

    var packageFormats: Set<PackageFormat> { get }

    /// Whether a file of one of its formats can hold anything of a game, told without the engine
    /// being ready. False keeps it out of the host's files, so a doubt is true.
    func mayRead(_ file: PackageSource) -> Bool

    /// Whether one build at this commit takes all of these packages together. Layered: one of them
    /// has files that go over those of the version below it.
    func combines(_ packages: [PackageFormat], layered: Bool, at commit: String) -> Bool

    var isUnmodified: Bool { get }

    /// Whether it reads its games only with the keys of the console they are from.
    var needsConsoleKeys: Bool { get }

    func isGame(_ application: URL) -> Bool

    func devices(for title: TitleID, version: Int64, at commit: String) -> [DeviceClass]

    func isReady(_ commit: String) -> Bool

    func prepare(_ commit: String) async throws(Reason)

    func remove(_ commit: String) async throws(Reason)

    func toolchain(for manifest: BuildManifest) async throws(Reason) -> Toolchain

    func compiler(at commit: String) async throws(Reason) -> Compiler?

    func describe(_ files: [PackageSource], at commit: String, control: URL) async throws(Reason) -> [SourceDescription?]

    /// False when there is none to find; throws only when the answer is unknown, so the host asks
    /// again later.
    func art(_ kind: ArtKind, of title: TitleID, to file: URL) async throws(Reason) -> Bool

    func build(_ job: EngineJob, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EngineOutput

    func nextParts(after artifact: ArtifactManifest, at commit: String) async -> [NextBuild.Part]?

    func learn(from artifacts: [ArtifactManifest]) async throws(Reason) -> Bool

    /// Whether this step of a build has next to nothing to do while the shader libraries stay.
    func makesShaders(in step: String) -> Bool

    func makesPipelines(_ artifact: ArtifactManifest) -> Bool

    func buildPipelines(_ job: EngineJob, architecture: String, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EnginePart

    func engineData(for parts: [(part: EnginePart, chunk: Chunk)]) throws(Reason) -> Data
}

extension EngineBuilder {
    public var isUnmodified: Bool { false }
    public func mayRead(_ file: PackageSource) -> Bool { true }

    public var needsConsoleKeys: Bool { false }

    public func combines(_ packages: [PackageFormat], layered: Bool, at commit: String) -> Bool { true }

    public func makesShaders(in step: String) -> Bool { false }

    public func learn(from artifacts: [ArtifactManifest]) async throws(Reason) -> Bool { false }

    public func devices(for title: TitleID, version: Int64, at commit: String) -> [DeviceClass] {
        traits.targets.map(\.device)
    }
}
