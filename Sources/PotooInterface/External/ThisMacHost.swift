import Foundation

/// This Mac as a build host for its owner and their friends, as the switch in settings shows it.
public enum ThisMacHostState: Hashable, Sendable {
    case off
    /// Serving; `card` says who the host is (its name, its friend code) once it has started.
    case on(card: HostCard?)
    /// Turned on, but the system holds the host back until the person allows it in Login Items.
    case needsApproval
}

/// One of the host's game folders: whether it can be read now, and what the host found in it
/// at its last look, nil until it has looked.
public struct HostGameFolder: Hashable, Sendable, Identifiable {
    public var folder: URL
    public var presence: FolderPresence
    public var found: GameFolderReport?

    public var id: URL { folder }

    public init(folder: URL, presence: FolderPresence, found: GameFolderReport? = nil) {
        self.folder = folder
        self.presence = presence
        self.found = found
    }
}

/// Where the host's games come from and where its builds go.
public struct HostFolders: Hashable, Sendable {
    public var games: [HostGameFolder]
    public var output: URL
    /// Whether `output` is the folder the app picks when the person hasn't chosen one.
    public var outputIsDefault: Bool
    /// False while the builds folder is on a drive that isn't connected; the host waits for it.
    public var outputConnected: Bool
    /// The free space on the builds folder's drive, when it can be read.
    public var outputAvailableBytes: Int64?

    public init(games: [HostGameFolder] = [], output: URL, outputIsDefault: Bool = true, outputConnected: Bool = true, outputAvailableBytes: Int64? = nil) {
        self.games = games
        self.output = output
        self.outputIsDefault = outputIsDefault
        self.outputConnected = outputConnected
        self.outputAvailableBytes = outputAvailableBytes
    }
}

/// What a build host keeps on this Mac, in bytes, for the question asked before removing it.
public struct HostContents: Hashable, Sendable {
    /// The engines it builds with and the tools they need, which are fetched again when needed.
    public var engines: Int64
    /// Its settings, its online identity and its log.
    public var settings: Int64
    /// Its finished builds and the files it made on the way; nil while their drive isn't connected.
    public var builds: Int64?

    public init(engines: Int64 = 0, settings: Int64 = 0, builds: Int64? = 0) {
        self.engines = engines
        self.settings = settings
        self.builds = builds
    }

    public var total: Int64 { engines + settings + (builds ?? 0) }
}

/// Runs a build host beside the app on a Mac: a background service that keeps building and
/// sending games while the app is closed, and that befriends the app's own person. Its game
/// folders and builds folder are kept whether it is on or off.
public protocol ThisMacHost: Sendable {
    func state() async -> ThisMacHostState
    func turnOn() async throws(Reason)
    func turnOff() async throws(Reason)
    func restart() async throws(Reason)
    /// Whether this Mac has ever been a host and still keeps something of it.
    func isSetUp() async -> Bool
    func contents() async -> HostContents
    /// Stops the host, tells the people who used it that it is gone, and deletes what it keeps.
    /// Its builds go only with `builds`. Game folders are never touched.
    func remove(builds: Bool) async throws(Reason)
    func started() async -> Date?
    func folders() async -> HostFolders
    /// Adds folders the host reads game files from, with their subfolders. A folder inside one
    /// already listed changes nothing; one that contains listed folders replaces them.
    func addGameFolders(_ folders: [URL]) async throws(Reason)
    /// Stops reading a folder. Its files are never touched.
    func removeGameFolder(_ folder: URL) async throws(Reason)
    /// Builds in `folder` from now on, nil for the default folder; the host restarts to take it.
    /// Builds already in the earlier folder stay there and are used again if it is chosen again.
    func setOutput(_ folder: URL?) async throws(Reason)
    /// The people besides the owner who asked to use the host or were allowed to; empty while
    /// the host is off.
    func people() async -> [HostPerson]
    /// Why the host is on and can't build, as it last said; nil while it can or is off.
    func problem() async -> Reason?
    /// The engines set up on this Mac, as the host last said, whether it is on or off.
    func engines() async -> [HostEngine]
    /// What the owner chose for an engine; kept whether the host is on or off.
    func setting(for engine: EngineID) async -> EngineSwitch
    /// Takes effect without a restart: what the host is building goes on.
    func set(_ engine: EngineID, to setting: EngineSwitch) async throws(Reason)
    /// How often the host looks for newer engines by itself; kept whether the host is on or off.
    func engineUpdates() async -> UpdateFrequency
    /// Takes effect without a restart.
    func setEngineUpdates(_ frequency: UpdateFrequency) async throws(Reason)
    /// How the look for newer engines stands, as the host last said.
    func engineCheck() async -> EngineCheck
    /// Tells the host what its owner decided: about a person, a job, a stored build or its engines. The host
    /// carries it out when it next runs.
    func order(_ order: HostOrder) async throws(Reason)
    /// The host's jobs and stored builds as it last wrote them; empty while it is off.
    func activity() async -> HostActivity
    /// One element whenever the host's jobs or stored builds may have changed.
    func activityChanges() async -> AsyncStream<Void>
    /// One element whenever the state, the folders or the people may have changed.
    func changes() async -> AsyncStream<Void>
    /// Whether the host compiles pipeline archives for the devices it builds for; off until the person turns it on.
    func makesPipelineArchives() async -> Bool
    /// Turns pipeline archives on or off; the host restarts to take it.
    func setMakesPipelineArchives(_ on: Bool) async throws(Reason)
}
