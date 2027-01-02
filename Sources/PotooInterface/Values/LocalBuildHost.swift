import Foundation

/// What an app on a Mac tells the build host running beside it: whose host it is, where
/// its games are and where its builds go. The app writes it; the host follows it.
public struct LocalHostSettings: Codable, Hashable, Sendable {
    public static let fileName = "settings.json"

    /// An invite link from the person the host belongs to, which the host answers with its
    /// friend request; nil until the host is first turned on.
    public var owner: String?
    /// Which build of the app's host program the system was last told to run, so an updated
    /// app registers its new one; nil while the host is off. Still set while the system has no
    /// host registered means the app ended halfway through registering one.
    public var program: String?
    /// Whether the host compiles pipeline archives for the devices it builds for. Off unless the
    /// owner turns it on.
    public var pipelineArchives: Bool
    /// The folders the host looks for game files in, in the order they were added.
    public var gameFolders: [String]
    /// The folder the host builds in and keeps its builds in; nil is one in the host's home.
    public var output: String?
    /// What the owner chose for each engine; `setting(for:in:)` says how one that isn't here is.
    public var engines: [EngineID: EngineSwitch]?
    /// How often the host looks for newer engines; nil is daily.
    public var engineUpdates: UpdateFrequency?

    public init(owner: String? = nil, program: String? = nil, pipelineArchives: Bool = false, gameFolders: [String] = [], output: String? = nil, engines: [EngineID: EngineSwitch]? = nil, engineUpdates: UpdateFrequency? = nil) {
        self.owner = owner
        self.program = program
        self.pipelineArchives = pipelineArchives
        self.gameFolders = gameFolders
        self.output = output
        self.engines = engines
        self.engineUpdates = engineUpdates
    }

    /// The engine a new host builds with before its owner chooses any.
    public static let firstEngine: EngineID = "nxnative"

    /// An engine nobody chose anything for is off, unless it is the first one or somebody set it up
    /// by hand in `home`.
    public func setting(for engine: EngineID, in home: URL) -> EngineSwitch {
        engines?[engine] ?? (engine == Self.firstEngine || EngineFolder(engine: engine, in: home).isSetUp ? .newest : .off)
    }

    /// The console keys a person imports into the app whose data is in `folder`.
    public static func consoleKeys(in folder: URL) -> URL {
        folder.appendingPathComponent("Console/prod.keys")
    }
}

/// An engine's folder in a build host's home: the versions the host knows, and the setup only the
/// engine's own adapter reads. An engine without a setup is one Potoo gets by itself.
public struct EngineFolder: Hashable, Sendable {
    public static let rootName = "engine-setups"

    public let engine: EngineID
    public let url: URL

    public init(engine: EngineID, in home: URL) {
        self.engine = engine
        url = Self.root(in: home).appendingPathComponent(engine.rawValue, isDirectory: true)
    }

    public static func root(in home: URL) -> URL {
        home.appendingPathComponent(rootName, isDirectory: true)
    }

    /// What the host fetched of its engines: their versions and the clones those come from.
    public static func files(in home: URL) -> URL {
        home.appendingPathComponent("engine-files", isDirectory: true)
    }

    /// Every engine that has a folder in `home`, by name.
    public static func all(in home: URL) -> [EngineFolder] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root(in: home).path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted().map { EngineFolder(engine: EngineID($0), in: home) }
    }

    /// Oldest first.
    public var versions: StoredFile<[EngineVersion]> { StoredFile(url.appendingPathComponent("versions.json")) }
    /// When the host last heard which release is the newest.
    public var lastCheck: StoredFile<Date> { StoredFile(url.appendingPathComponent("last-check.json")) }
    public var setup: URL { url.appendingPathComponent("setup.json") }
    public var isSetUp: Bool { FileManager.default.fileExists(atPath: setup.path) }
}

/// Who a running host is in Burrow, written into its home so the owner's app on the same Mac
/// can recognise the host's friend request.
public struct HostCard: Codable, Hashable, Sendable {
    public static let fileName = "host-card.json"

    /// The host's Burrow person id.
    public var person: String
    /// The host's friend code, for people who add it by hand.
    public var friendCode: String
    /// The host's name as its friends see it.
    public var name: String

    public init(person: String, friendCode: String, name: String) {
        self.person = person
        self.friendCode = friendCode
        self.name = name
    }
}

/// Whether a folder the person chose can be read right now.
public enum FolderPresence: String, Codable, Hashable, Sendable {
    case connected
    /// The folder is on a drive that isn't connected; what was read from it is kept.
    case disconnected
    /// The drive is there and the folder isn't: moved, renamed or deleted.
    case missing

    /// Where the system mounts drives.
    public static let volumes = URL(fileURLWithPath: "/Volumes", isDirectory: true)

    /// A folder below `volumes/<name>` whose `<name>` isn't there is on a drive that isn't connected.
    public static func of(_ folder: URL, volumes: URL = volumes) -> FolderPresence {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue { return .connected }
        let volume = volumeName(of: folder, volumes: volumes)
        if !volume.isEmpty, !FileManager.default.fileExists(atPath: volumes.appendingPathComponent(volume).path) {
            return .disconnected
        }
        return .missing
    }

    /// The name of the drive a folder is on, as the system mounts it, or empty for the start-up disk.
    public static func volumeName(of folder: URL, volumes: URL = volumes) -> String {
        let parts = folder.standardizedFileURL.pathComponents
        let mounts = volumes.standardizedFileURL.pathComponents
        guard parts.count > mounts.count, Array(parts.prefix(mounts.count)) == mounts else { return "" }
        return parts[mounts.count]
    }
}

/// What the host found in one of its game folders, as of its last look.
public struct GameFolderReport: Codable, Hashable, Sendable {
    public var path: String
    /// Game files the host knows in the folder and its subfolders.
    public var files: Int
    /// Games among them: titles with a base game file.
    public var games: Int
    /// Files the host has found and not read yet.
    public var pending: Int
    /// Why the host can't read the folder, or can't build with some of its files yet.
    public var problem: Reason?

    public init(path: String, files: Int = 0, games: Int = 0, pending: Int = 0, problem: Reason? = nil) {
        self.path = path
        self.files = files
        self.games = games
        self.pending = pending
        self.problem = problem
    }
}

/// Someone other than the owner at a host's door or inside: a person who asked to be its
/// friend, or one the owner allowed, who gets its catalog and may ask it for builds.
public struct HostPerson: Codable, Hashable, Sendable, Identifiable {
    /// The person's Burrow id.
    public var id: String
    public var name: String
    /// False while the person's request waits for the owner's answer.
    public var isAllowed: Bool

    public init(id: String, name: String, isAllowed: Bool) {
        self.id = id
        self.name = name
        self.isAllowed = isAllowed
    }
}

/// The host's report to the app beside it, written into its home whenever what it says changes:
/// what its game folders hold, which engines it has, who asks for or has its service besides the owner, and what
/// keeps it from building.
public struct HostReport: Codable, Hashable, Sendable {
    public static let fileName = "host-report.json"

    public var folders: [GameFolderReport]
    public var people: [HostPerson]
    /// Why the host can't build now; it goes on serving what it has and keeps trying.
    public var problem: Reason?
    /// The engines set up on it, also those that are off; nil until the host has looked.
    public var engines: [HostEngine]?
    /// How its look for newer engines stands; nil until the host has looked.
    public var engineCheck: EngineCheck?

    public init(folders: [GameFolderReport] = [], people: [HostPerson] = [], problem: Reason? = nil, engines: [HostEngine]? = nil, engineCheck: EngineCheck? = nil) {
        self.folders = folders
        self.people = people
        self.problem = problem
        self.engines = engines
        self.engineCheck = engineCheck
    }
}

/// The list of game folders as a person edits it: one entry per folder, however it is spelled,
/// and never a folder inside another, since a folder is read with its subfolders.
public enum GameFolderList {
    public static func normalized(_ path: String) -> String {
        let standard = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
        return standard.count > 1 && standard.hasSuffix("/") ? String(standard.dropLast()) : standard
    }

    /// `folders` with `path` at the end. A folder already covered by one in the list changes
    /// nothing; a folder that covers others replaces them.
    public static func adding(_ path: String, to folders: [String]) -> [String] {
        let new = normalized(path)
        guard !folders.contains(where: { covers($0, new) }) else { return folders }
        return folders.filter { !covers(new, $0) } + [new]
    }

    public static func removing(_ path: String, from folders: [String]) -> [String] {
        let gone = normalized(path)
        return folders.filter { normalized($0) != gone }
    }

    /// Whether `inner` is `outer` or inside it.
    public static func covers(_ outer: String, _ inner: String) -> Bool {
        let outer = normalized(outer)
        let inner = normalized(inner)
        return inner == outer || inner.hasPrefix(outer == "/" ? outer : outer + "/")
    }
}
