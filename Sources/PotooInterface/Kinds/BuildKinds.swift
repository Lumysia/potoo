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
        /// The host's engines that can build it, and the devices each builds it for.
        public var engines: [EngineID: [DeviceClass]]

        public init(update: Digest?, number: Int64, display: String? = nil, engines: [EngineID: [DeviceClass]]) {
            self.update = update
            self.number = number
            self.display = display
            self.engines = engines
        }
    }

    public struct Content: Codable, Hashable, Sendable {
        public var digest: Digest
        /// The add-on's own name, in every language its package carries.
        public var name: LocalizedText

        public init(digest: Digest, name: LocalizedText) {
            self.digest = digest
            self.name = name
        }
    }

    public var title: TitleID
    /// The game's own name, in every language its package carries.
    public var name: LocalizedText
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

    public init(title: TitleID, name: LocalizedText, base: Digest, versions: [Version], dlc: [Content] = [], covers: [String: CoverImage] = [:], banner: CoverImage? = nil, next: [NextBuild]? = nil) {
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

    /// The cover to show to someone who reads `languages`, by `bestMatch(for:)`.
    public func cover(for languages: [String]) -> CoverImage? {
        covers.bestMatch(for: languages)
    }
}

/// A game a build host has files of and can't build yet.
public struct WaitingGame: Codable, Hashable, Sendable {
    /// The game's own name, or its file's while no engine has read it.
    public var name: LocalizedText
    public var reason: Reason

    public init(name: LocalizedText, reason: Reason) {
        self.name = name
        self.reason = reason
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
    public static let descriptor = DataKindDescriptor(name: "potoo.host-catalog", version: 3, category: .message(.app), maximumBytes: DataKindDescriptor.largestBytes)

    public var games: [HostGame]
    /// The games it has files of and can't build yet; nil from a host that doesn't say.
    public var waiting: [WaitingGame]?
    /// The engines it builds with, the one it prefers first. An engine its owner turned off isn't here.
    public var engines: [EngineOffer]
    /// Settings that change the build, registered by the build service.
    public var settings: [SettingDefinition]
    public var published: Date

    public init(games: [HostGame], waiting: [WaitingGame]? = nil, engines: [EngineOffer], settings: [SettingDefinition] = [], published: Date) {
        self.games = games
        self.waiting = waiting
        self.engines = engines
        self.settings = settings
        self.published = published
    }

    /// The same for two catalogs that offer the same, whenever they were published.
    public var offer: Digest {
        get throws(Reason) {
            var undated = self
            undated.published = Date(timeIntervalSince1970: 0)
            return .sha256(of: try Wire.encode(undated))
        }
    }
}

/// Message from a build host in place of a `HostCatalog` longer than a message may be. The
/// catalog, encoded as in its own message, is this one's only attachment.
public struct LongHostCatalog: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.long-host-catalog", version: 1, category: .message(.app))
    /// A longer file is no catalog and isn't fetched.
    public static let largestFile: UInt64 = 16 * 1024 * 1024

    /// The version of `HostCatalog` the file is written in.
    public var version: UInt32
    /// The catalog's `offer`.
    public var offer: Digest
    public var published: Date

    public init(offer: Digest, published: Date) {
        version = HostCatalog.descriptor.version
        self.offer = offer
        self.published = published
    }
}

/// Message from a device to a build host asking for a build. Code mod files travel as its
/// attachments, visible only to the sender and the host.
public struct BuildRequest: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.build-request", version: 1, category: .message(.app), retention: .days(30))
    /// What a request's files may take together. Code mods patch a game's program, which is tens
    /// of megabytes; a device sends no more, and a host fetches none of a request that brings more.
    public static let largestAttachments: UInt64 = 128 * 1024 * 1024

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

    /// Throws `tooLarge` when files of these sizes are more than a request may bring.
    public static func checkAttachments(_ sizes: [UInt64]) throws(Reason) {
        var room = largestAttachments
        for size in sizes {
            guard size <= room else { throw Reason.tooLarge.with(["limit": "\(largestAttachments)"]) }
            room -= size
        }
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
    /// The job that builds it; requests for the same manifest share one.
    public var job: BuildJobID

    public init(request: BuildRequestID, job: BuildJobID) {
        self.request = request
        self.job = job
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

    public var device: DeviceRef
    public var chunks: [Digest]

    public init(device: DeviceRef, chunks: [Digest]) {
        self.device = device
        self.chunks = chunks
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
    public var elapsed: Duration {
        get { .milliseconds(elapsedMilliseconds) }
        set { elapsedMilliseconds = newValue.milliseconds }
    }
    /// What the step is doing right now, in the engine's words, when it says.
    public var detail: String?
    /// True when `progress` counts bytes, not things.
    public var countsBytes: Bool
    /// The things `progress` counts, in the engine's words ("files"), when it says and they aren't bytes.
    public var unit: String?
    /// True when the total of `progress` is the engine's estimate.
    public var totalIsEstimate: Bool
    /// How far the whole job is, 0 to 1, each planned step weighing the same. It never goes
    /// down while a job runs; nil until the engine says how many steps there are.
    public var overall: Double?
    /// About how long the whole job still takes; nil until the host has anything to tell it from.
    public var remaining: Duration? {
        get { remainingMilliseconds.map { .milliseconds($0) } }
        set { remainingMilliseconds = newValue?.milliseconds }
    }

    /// Burrow refuses integers past 64 signed bits, which `Duration` encodes itself with.
    private var elapsedMilliseconds: Int64
    private var remainingMilliseconds: Int64?

    public init(job: BuildJobID, requests: [BuildRequestID], step: BuildStep, stepIndex: Int, stepCount: Int, progress: WorkProgress? = nil, elapsed: Duration, detail: String? = nil, countsBytes: Bool = false, unit: String? = nil, totalIsEstimate: Bool = false, overall: Double? = nil, remaining: Duration? = nil) {
        self.job = job
        self.requests = requests
        self.step = step
        self.stepIndex = stepIndex
        self.stepCount = stepCount
        self.progress = progress
        elapsedMilliseconds = elapsed.milliseconds
        self.detail = detail
        self.countsBytes = countsBytes
        self.unit = unit
        self.totalIsEstimate = totalIsEstimate
        self.overall = overall
        remainingMilliseconds = remaining?.milliseconds
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        job = try values.decode(BuildJobID.self, forKey: .job)
        requests = try values.decode([BuildRequestID].self, forKey: .requests)
        step = try values.decode(BuildStep.self, forKey: .step)
        stepIndex = try values.decode(Int.self, forKey: .stepIndex)
        stepCount = try values.decode(Int.self, forKey: .stepCount)
        progress = try values.decodeIfPresent(WorkProgress.self, forKey: .progress)
        elapsedMilliseconds = try values.decode(Int64.self, forKey: .elapsedMilliseconds)
        detail = try values.decodeIfPresent(String.self, forKey: .detail)
        countsBytes = try values.decodeIfPresent(Bool.self, forKey: .countsBytes) ?? false
        unit = try values.decodeIfPresent(String.self, forKey: .unit)
        totalIsEstimate = try values.decodeIfPresent(Bool.self, forKey: .totalIsEstimate) ?? false
        overall = try values.decodeIfPresent(Double.self, forKey: .overall)
        remainingMilliseconds = try values.decodeIfPresent(Int64.self, forKey: .remainingMilliseconds)
    }
}

/// A build that waits for its turn on a host.
public struct QueuedBuild: Codable, Hashable, Sendable {
    public var requests: [BuildRequestID]
    /// How many builds the host makes before this one; 0 when it is about to start or go on.
    public var ahead: Int
    /// About how long the build takes once it runs, without what the host has made already; nil
    /// while the host has nothing to tell it from.
    public var remaining: Duration? {
        get { remainingMilliseconds.map { .milliseconds($0) } }
        set { remainingMilliseconds = newValue?.milliseconds }
    }

    private var remainingMilliseconds: Int64?

    public init(requests: [BuildRequestID], ahead: Int, remaining: Duration? = nil) {
        self.requests = requests
        self.ahead = ahead
        remainingMilliseconds = remaining?.milliseconds
    }
}

/// Where a requested build stands on its host.
public enum BuildStanding: Hashable, Sendable {
    /// `ahead` builds come before it; 0 when it is about to start. `remaining` is about how long
    /// it takes once it runs, when the host can tell.
    case queued(ahead: Int, remaining: Duration? = nil)
    case running(BuildProgress)
}

/// A build host's status: online, and its jobs' progress, updated at most once a second.
public struct HostStatus: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.host-status", version: 2, category: .status(.ownAndFriends, expiry: .seconds(90)))

    public var freeBytes: Int64
    public var queued: Int
    public var jobs: [BuildProgress]
    /// Why the host works on none of the jobs that wait for it; nil while it works or nothing waits.
    public var paused: Reason?
    /// The builds that wait for their turn; only whoever asked knows a request's id, so it tells
    /// nobody what others build. Nil from a host that doesn't say.
    public var queue: [QueuedBuild]?

    public init(freeBytes: Int64, queued: Int = 0, jobs: [BuildProgress] = [], paused: Reason? = nil, queue: [QueuedBuild]? = nil) {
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
        guard let waiting = queue?.first(where: { $0.requests.contains(request) }) else { return nil }
        if waiting.ahead == 0, case .running = last { return last }
        return .queued(ahead: waiting.ahead, remaining: waiting.remaining)
    }
}

/// A message that names chunk files, which travel beside it so the receiver knows the sender
/// holds them.
public protocol FileCarrying: DataKind {
    /// The files the message names, by the transport's file id.
    var files: [Digest] { get }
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
