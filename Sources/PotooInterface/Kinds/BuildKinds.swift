import Foundation

/// A game a build host offers.
public struct HostGame: Codable, Hashable, Sendable {
    public struct Version: Codable, Hashable, Sendable {
        /// The update's digest; nil for the base game alone.
        public var update: Digest?
        /// The package's version number.
        public var number: Int64
        /// The version the game shows players (`1.2.0`); nil when its package names none.
        public var display: String?

        public init(update: Digest?, number: Int64, display: String? = nil) {
            self.update = update
            self.number = number
            self.display = display
        }

    }

    public struct Content: Codable, Hashable, Sendable {
        public var digest: Digest
        public var name: String

        public init(digest: Digest, name: String) {
            self.digest = digest
            self.name = name
        }
    }

    public var title: TitleID
    public var name: String
    public var base: Digest
    public var versions: [Version]
    public var dlc: [Content]
    /// The game's own square art, one image per language it carries, keyed by BCP-47 language
    /// tag; fetched from the host with `BuildServiceClient.fetchCover`.
    public var covers: [String: CoverImage]
    /// The game's wide key art (16:9) from its shop listing, when the host found one; fetched
    /// like a cover.
    public var banner: CoverImage?
    /// What the next builds of the game will be made of, for each platform and set of game files
    /// the host has built; nil from a host that doesn't say.
    public var next: [NextBuild]?

    public init(title: TitleID, name: String, base: Digest, versions: [Version], dlc: [Content] = [], covers: [String: CoverImage] = [:], banner: CoverImage? = nil, next: [NextBuild]? = nil) {
        self.title = title
        self.name = name
        self.base = base
        self.versions = versions
        self.dlc = dlc
        self.covers = covers
        self.banner = banner
        self.next = next
    }

    /// Every image the host offers for the game.
    public var images: [CoverImage] {
        Array(covers.values) + [banner].compactMap(\.self)
    }

    /// The cover to show to someone who reads `languages` (most preferred first). For the first
    /// of them the game has in the same script, its region's image, else the image of the
    /// language's main region, else any of that language; with none of them, American English,
    /// else any.
    public func cover(for languages: [String]) -> CoverImage? {
        let offered = covers.keys.sorted().map { ($0, LanguageTag($0)) }
        for wanted in languages.map(LanguageTag.init) {
            let same = offered.filter { $0.1.language == wanted.language && $0.1.script == wanted.script }
            let home = LanguageTag(wanted.language).region
            if let tag = same.first(where: { $0.1.region == wanted.region }) ?? same.first(where: { $0.1.region == home }) ?? same.first {
                return covers[tag.0]
            }
        }
        return covers["en-US"] ?? offered.first.flatMap { covers[$0.0] }
    }
}

/// A BCP-47 tag with its likely script and region filled in (`zh-TW` is `zh-Hant-TW`).
struct LanguageTag {
    let language: String
    let script: String?
    let region: String?

    init(_ tag: String) {
        let full = Locale.Language(identifier: tag).maximalIdentifier
        let parts = Locale.Language(identifier: full)
        language = parts.languageCode?.identifier ?? tag.lowercased()
        script = parts.script?.identifier
        region = parts.region?.identifier
    }
}

/// One image a host offers, fetched by its digest.
public struct CoverImage: Codable, Hashable, Sendable {
    public var digest: Digest
    public var size: Int64

    public init(digest: Digest, size: Int64) {
        self.digest = digest
        self.size = size
    }
}

/// Message from a build host to each person allowed to use it: what it can build.
/// A newer catalog replaces the older one.
public struct HostCatalog: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.host-catalog", version: 1, category: .message(.app), maximumBytes: DataKindDescriptor.largestBytes)

    public var games: [HostGame]
    public var engine: EngineID
    public var engineCommit: String
    public var targets: [BuildTarget]
    /// Settings that change the build, registered by the build service.
    public var settings: [SettingDefinition]
    public var published: Date

    public init(games: [HostGame], engine: EngineID, engineCommit: String, targets: [BuildTarget], settings: [SettingDefinition] = [], published: Date) {
        self.games = games
        self.engine = engine
        self.engineCommit = engineCommit
        self.targets = targets
        self.settings = settings
        self.published = published
    }
}

/// Message from a device to a build host asking for a build. Code mod files travel as its
/// attachments, visible only to the sender and the host.
public struct BuildRequest: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.build-request", version: 1, category: .message(.app), retention: .days(30))

    public var id: BuildRequestID
    public var manifest: BuildManifest
    public var device: DeviceInfo
    /// Chunks the device already has, so the host can say which it will reuse.
    public var heldChunks: [Digest]

    public init(id: BuildRequestID = .random(), manifest: BuildManifest, device: DeviceInfo, heldChunks: [Digest] = []) {
        self.id = id
        self.manifest = manifest
        self.device = device
        self.heldChunks = heldChunks
    }
}

/// Message from a device withdrawing its request; the job stops only when nobody else waits on it.
public struct BuildCancel: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.build-cancel", version: 1, category: .message(.app), retention: .days(30))

    public var request: BuildRequestID

    public init(request: BuildRequestID) {
        self.request = request
    }
}

/// A build step as planned or run.
public struct BuildStep: Codable, Hashable, Sendable {
    public var name: String
    /// True when the step's inputs are unchanged and its result is reused.
    public var reused: Bool
    /// Why the step runs again, when it does: the input that changed.
    public var rerunReason: String?

    public init(name: String, reused: Bool, rerunReason: String? = nil) {
        self.name = name
        self.reused = reused
        self.rerunReason = rerunReason
    }
}

/// Message from a host accepting a request: the job it joined and the planned steps.
public struct BuildAccepted: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.build-accepted", version: 1, category: .message(.app), retention: .days(30))

    public var request: BuildRequestID
    public var job: BuildJobID
    public var steps: [BuildStep]
    /// True when the request joined a job already running for the same manifest.
    public var joinedRunningJob: Bool

    public init(request: BuildRequestID, job: BuildJobID, steps: [BuildStep], joinedRunningJob: Bool = false) {
        self.request = request
        self.job = job
        self.steps = steps
        self.joinedRunningJob = joinedRunningJob
    }
}

/// Message from a host: one chunk is ready to fetch before the whole build ends.
public struct BuildChunkReady: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.build-chunk-ready", version: 1, category: .message(.app), retention: .days(30))

    public var request: BuildRequestID
    public var chunk: Chunk

    public init(request: BuildRequestID, chunk: Chunk) {
        self.request = request
        self.chunk = chunk
    }
}

/// Message from a host when a request's build ends.
public struct BuildFinished: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.build-finished", version: 1, category: .message(.app), maximumBytes: DataKindDescriptor.largestBytes, retention: .days(30))

    public enum Result: Codable, Hashable, Sendable {
        case built(ArtifactManifest)
        /// The failed step and the last lines of its log.
        case failed(step: String, logTail: [String], reason: Reason)
    }

    public var request: BuildRequestID
    public var result: Result

    public init(request: BuildRequestID, result: Result) {
        self.request = request
        self.result = result
    }
}

/// Message from a host to a device: the pipeline archive for the GPU architecture the build
/// request named, made after the build because it takes far longer. The device plays without
/// one meanwhile and adds it to the installed build without a switch. The chunk's variant is
/// the architecture.
public struct PipelineReady: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.pipeline-ready", version: 1, category: .message(.app), retention: .days(30))

    public var request: BuildRequestID
    public var chunk: Chunk

    public init(request: BuildRequestID, chunk: Chunk) {
        self.request = request
        self.chunk = chunk
    }
}

/// Message from a host to a device: no pipeline archive will come for this build request. The
/// game still plays, building its pipelines as it goes.
public struct PipelineFailed: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.pipeline-failed", version: 1, category: .message(.app), retention: .days(30))

    public var request: BuildRequestID
    public var reason: Reason

    public init(request: BuildRequestID, reason: Reason) {
        self.request = request
        self.reason = reason
    }
}

/// Message from a device to a host: the chunks it keeps, which the host must not clean up.
public struct HeldChunks: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.held-chunks", version: 1, category: .message(.app), maximumBytes: DataKindDescriptor.largestBytes)

    public var device: DeviceID
    public var chunks: [Digest]

    public init(device: DeviceID, chunks: [Digest]) {
        self.device = device
        self.chunks = chunks
    }
}

/// Message from a host asking the requesting device to run a capture session with a temporary
/// build, because the host can't capture this game itself.
public struct CaptureRequest: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.capture-request", version: 1, category: .message(.app), maximumBytes: DataKindDescriptor.largestBytes, retention: .days(30))

    public var id: CaptureID
    public var request: BuildRequestID
    public var artifact: ArtifactManifest

    public init(id: CaptureID = .random(), request: BuildRequestID, artifact: ArtifactManifest) {
        self.id = id
        self.request = request
        self.artifact = artifact
    }
}

/// Message from a device returning what a capture session caught; the files are attachments.
public struct CaptureResult: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.capture-result", version: 1, category: .message(.app), retention: .days(30))

    public var capture: CaptureID
    public var files: [Digest]

    public init(capture: CaptureID, files: [Digest]) {
        self.capture = capture
        self.files = files
    }
}

/// One job's progress in a host's status.
public struct BuildProgress: Codable, Hashable, Sendable {
    public var job: BuildJobID
    public var requests: [BuildRequestID]
    public var step: BuildStep
    public var stepIndex: Int
    public var stepCount: Int
    /// What the step has counted so far, nil while it counts nothing.
    public var progress: WorkProgress?
    public var elapsed: Duration
    /// What the step is doing right now, in the engine's words, when it says.
    public var detail: String?
    /// True when `progress` counts bytes, not things.
    public var countsBytes: Bool
    /// True when the total of `progress` is the engine's estimate.
    public var totalIsEstimate: Bool
    /// How far the whole job is, 0 to 1, each planned step weighing the same. It never goes
    /// down while a job runs; nil until the engine says how many steps there are.
    public var overall: Double?
    /// The time left in this step at the rate of its last minute, when the engine can tell.
    public var stepRemaining: Duration?

    public init(job: BuildJobID, requests: [BuildRequestID], step: BuildStep, stepIndex: Int, stepCount: Int, progress: WorkProgress? = nil, elapsed: Duration, detail: String? = nil, countsBytes: Bool = false, totalIsEstimate: Bool = false, overall: Double? = nil, stepRemaining: Duration? = nil) {
        self.job = job
        self.requests = requests
        self.step = step
        self.stepIndex = stepIndex
        self.stepCount = stepCount
        self.progress = progress
        self.elapsed = elapsed
        self.detail = detail
        self.countsBytes = countsBytes
        self.totalIsEstimate = totalIsEstimate
        self.overall = overall
        self.stepRemaining = stepRemaining
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        job = try values.decode(BuildJobID.self, forKey: .job)
        requests = try values.decode([BuildRequestID].self, forKey: .requests)
        step = try values.decode(BuildStep.self, forKey: .step)
        stepIndex = try values.decode(Int.self, forKey: .stepIndex)
        stepCount = try values.decode(Int.self, forKey: .stepCount)
        progress = try values.decodeIfPresent(WorkProgress.self, forKey: .progress)
        elapsed = try values.decode(Duration.self, forKey: .elapsed)
        detail = try values.decodeIfPresent(String.self, forKey: .detail)
        countsBytes = try values.decodeIfPresent(Bool.self, forKey: .countsBytes) ?? false
        totalIsEstimate = try values.decodeIfPresent(Bool.self, forKey: .totalIsEstimate) ?? false
        overall = try values.decodeIfPresent(Double.self, forKey: .overall)
        stepRemaining = try values.decodeIfPresent(Duration.self, forKey: .stepRemaining)
    }
}

/// A build that waits for its turn on a host.
public struct QueuedBuild: Codable, Hashable, Sendable {
    public var requests: [BuildRequestID]
    /// How many builds the host makes before this one; 0 when it is about to start or go on.
    public var ahead: Int

    public init(requests: [BuildRequestID], ahead: Int) {
        self.requests = requests
        self.ahead = ahead
    }
}

/// Where a requested build stands on its host.
public enum BuildStanding: Hashable, Sendable {
    /// `ahead` builds come before it; 0 when it is about to start.
    case queued(ahead: Int)
    case running(BuildProgress)
}

/// A build host's status: online, what it can build, and its jobs' progress, updated at most once a second.
public struct HostStatus: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.host-status", version: 1, category: .status(.ownAndFriends, expiry: .seconds(90)))

    public var engine: EngineID
    public var engineCommit: String
    public var targets: [BuildTarget]
    public var freeBytes: Int64
    public var queued: Int
    public var jobs: [BuildProgress]
    /// Why the host works on none of the jobs that wait for it; nil while it works or nothing waits.
    public var paused: Reason?
    /// The builds that wait for their turn; only whoever asked knows a request's id, so it tells
    /// nobody what others build. Nil from a host that doesn't say.
    public var queue: [QueuedBuild]?

    public init(engine: EngineID, engineCommit: String, targets: [BuildTarget], freeBytes: Int64, queued: Int = 0, jobs: [BuildProgress] = [], paused: Reason? = nil, queue: [QueuedBuild]? = nil) {
        self.engine = engine
        self.engineCommit = engineCommit
        self.targets = targets
        self.freeBytes = freeBytes
        self.queued = queued
        self.jobs = jobs
        self.paused = paused
        self.queue = queue
    }

    /// Where `request` stands, nil when the status doesn't name it. A build that ran and is next
    /// again, because the host stopped or made way, goes on from where it was, so `last` stands.
    public func standing(of request: BuildRequestID, after last: BuildStanding?) -> BuildStanding? {
        if let running = jobs.first(where: { $0.requests.contains(request) }) { return .running(running) }
        guard let ahead = queue?.first(where: { $0.requests.contains(request) })?.ahead else { return nil }
        if ahead == 0, case .running = last { return last }
        return .queued(ahead: ahead)
    }
}

/// A message that names chunk files, which travel beside it so the receiver knows the sender
/// holds them.
public protocol FileCarrying: DataKind {
    /// The files the message names, by the transport's file id.
    var files: [Digest] { get }
}

extension BuildChunkReady: FileCarrying {
    public var files: [Digest] { [chunk.digest] }
}

extension BuildFinished: FileCarrying {
    public var files: [Digest] {
        guard case .built(let artifact) = result else { return [] }
        return artifact.chunks.map(\.digest)
    }
}

extension PipelineReady: FileCarrying {
    public var files: [Digest] { [chunk.digest] }
}
