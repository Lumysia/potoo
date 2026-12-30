import Foundation

/// One job of a build host as its owner sees it: what it makes, for whom, where it stands and,
/// when it failed, where and why.
public struct HostJob: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case game, pipelines
    }

    public enum State: String, Codable, Sendable {
        case queued, running, built, failed, cancelled

        public var isOpen: Bool { self == .queued || self == .running }
    }

    /// One finished step with the time it took.
    public struct Step: Codable, Hashable, Sendable {
        public var name: String
        public var seconds: Double
        public var ok: Bool
        public var summary: String

        public init(name: String, seconds: Double, ok: Bool, summary: String) {
            self.name = name
            self.seconds = seconds
            self.ok = ok
            self.summary = summary
        }
    }

    public var id: String
    public var kind: Kind
    public var state: State
    public var title: TitleID
    /// The game's name as the host's catalog shows it.
    public var name: String
    public var platform: Platform
    public var engine: BuildEngine
    /// The people waiting for it or answered by it, by name once the host knows them.
    public var askedBy: [String]
    public var created: Date
    public var started: Date?
    public var finished: Date?
    /// Where a running job is, as its host reports it to the devices that wait for it.
    public var progress: BuildProgress?
    public var steps: [Step]
    /// Where a failed job stopped, the engine's last lines and the reason's code.
    public var failedStep: String?
    public var logTail: [String]
    public var reason: String?

    public init(id: String, kind: Kind, state: State, title: TitleID, name: String, platform: Platform, engine: BuildEngine, askedBy: [String] = [], created: Date, started: Date? = nil, finished: Date? = nil, progress: BuildProgress? = nil, steps: [Step] = [], failedStep: String? = nil, logTail: [String] = [], reason: String? = nil) {
        self.id = id
        self.kind = kind
        self.state = state
        self.title = title
        self.name = name
        self.platform = platform
        self.engine = engine
        self.askedBy = askedBy
        self.created = created
        self.started = started
        self.finished = finished
        self.progress = progress
        self.steps = steps
        self.failedStep = failedStep
        self.logTail = logTail
        self.reason = reason
    }
}

/// A finished build a host keeps, ready to hand to any device that asks for the same thing.
public struct StoredBuild: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: TitleID
    public var name: String
    public var platform: Platform
    public var engine: BuildEngine
    /// The size of everything a device would download for it.
    public var bytes: Int64
    public var finished: Date
    public var lastUsed: Date

    public init(id: String, title: TitleID, name: String, platform: Platform, engine: BuildEngine, bytes: Int64, finished: Date, lastUsed: Date) {
        self.id = id
        self.title = title
        self.name = name
        self.platform = platform
        self.engine = engine
        self.bytes = bytes
        self.finished = finished
        self.lastUsed = lastUsed
    }
}

/// What a host is doing and what it holds, written for the app beside it into the `activity`
/// folder of its home whenever it changes: open jobs first, then the newest finished ones.
public struct HostActivity: Codable, Hashable, Sendable {
    public static let folderName = "activity"
    public static let fileName = "host-activity.json"

    public var jobs: [HostJob]
    public var builds: [StoredBuild]
    /// The engines the host offers; a stored build made with anything else is no longer what its
    /// catalog offers.
    public var engines: [EngineOffer]
    /// What the stored builds take together, a file several of them share counted once.
    public var storedBytes: Int64
    /// What the host's work waits for; nil while it may work.
    public var paused: Reason?

    public init(jobs: [HostJob] = [], builds: [StoredBuild] = [], engines: [EngineOffer] = [], storedBytes: Int64 = 0, paused: Reason? = nil) {
        self.jobs = jobs
        self.builds = builds
        self.engines = engines
        self.storedBytes = storedBytes
        self.paused = paused
    }

    /// Whether a build is under way that stopping the host would interrupt.
    public var isBuilding: Bool { jobs.contains { $0.state == .running } }

    /// Returns once `isBuilding` says no, asked now and after each of `changes`.
    public static func buildsEnd(_ changes: AsyncStream<Void>, isBuilding: () -> Bool) async {
        guard isBuilding() else { return }
        for await _ in changes where !isBuilding() { return }
    }
}

/// Something the owner tells their host through the app beside it, dropped as a file into the
/// `orders` folder of the host's home; the host carries it out and removes the file.
public enum HostOrder: Codable, Hashable, Sendable {
    public static let folderName = "orders"

    /// Allowing takes a person's waiting request; not allowing declines it or removes someone
    /// allowed before.
    case answer(person: String, allow: Bool)
    /// Stops a queued or running job; whoever waits for it is told it was cancelled.
    case cancel(job: String)
    /// Queues a failed or cancelled job's build once more, for nobody in particular: whoever
    /// asks next gets it at once.
    case buildAgain(job: String)
    /// Builds a game the host has for a platform before anyone asks, as a device would ask for
    /// it by default (its newest update, every add-on, no mods), so that device only downloads.
    case build(title: TitleID, platform: Platform)
    /// Removes a stored build and every file only it uses.
    case delete(build: String)
    /// Looks for newer engines now, whatever the owner chose for how often.
    case checkEngines
}
