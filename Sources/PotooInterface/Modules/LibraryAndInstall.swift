import Foundation

/// A game in the library with everything the library knows about it.
public struct LibraryItem: Hashable, Sendable {
    public var entry: LibraryEntry
    public var collections: Set<String>
    public var choice: PlayChoice?

    public init(entry: LibraryEntry, collections: Set<String> = [], choice: PlayChoice? = nil) {
        self.entry = entry
        self.collections = collections
        self.choice = choice
    }

    public var isFavorite: Bool { collections.contains(CollectionMembership.favorites) }
}

public enum LibraryChange: Hashable, Sendable {
    case items
    /// A game's play choice changed; its build manifest changes with it.
    case choice(TitleID)
}

/// The games on this device and how each one is played, the same for every player on it, as a
/// console's home menu is.
public protocol DeviceGames: Sendable {
    /// Adds a game a build host offers.
    func add(_ game: HostGame, from host: PersonRef) async throws(Reason)
    /// Takes what `host`'s catalog now says of the games added from it, such as their names.
    func update(from games: [HostGame], on host: PersonRef) async throws(Reason)
    func remove(_ title: TitleID) async throws(Reason)
    func choice(for title: TitleID) async -> PlayChoice?
    /// Stores how the game is played on this device; its install follows with a new build.
    func choose(_ choice: PlayChoice) async throws(Reason)
    func changes() -> AsyncStream<LibraryChange>
}

/// The device's games as the open player sees them, with their collections, which sync to their
/// own devices as personal records.
public protocol GameLibrary: DeviceGames {
    func items() async throws(Reason) -> [LibraryItem]
    func item(_ title: TitleID) async -> LibraryItem?
    func setMember(_ title: TitleID, of collection: String, _ isMember: Bool) async throws(Reason)
}

/// Space the player can free on this device.
public struct Reclaimable: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// The previous build kept for rollback.
        case fallback
        /// The installed build itself and the previous one kept beside it, so `fallback` is part of
        /// it; an update then downloads in full.
        case installed
        /// What the engine cached for the game outside its install; it names no builds, since
        /// clearing it is safe at any time.
        case cache
    }

    public var title: TitleID
    public var kind: Kind
    /// What giving the offer up frees.
    public var bytes: Int64
    /// What the offer's files take beyond `bytes` and stays after it is given up, because the
    /// build host this Mac runs holds the same files; always 0 on a device without one.
    public var shared: Int64
    public var lastPlayed: Date?
    /// The builds the offer gives up. `reclaim` refuses an offer whose builds are no longer the
    /// ones it names; ask `reclaimable()` again.
    public var builds: Set<BuildRequestID>

    /// What the offer's files take on the disk, each file once.
    public var size: Int64 { bytes + shared }

    public init(title: TitleID, kind: Kind, bytes: Int64, shared: Int64 = 0, lastPlayed: Date? = nil, builds: Set<BuildRequestID>) {
        self.title = title
        self.kind = kind
        self.bytes = bytes
        self.shared = shared
        self.lastPlayed = lastPlayed
        self.builds = builds
    }
}

/// Where a game's preparation is now.
public struct InstallProgress: Hashable, Sendable {
    public var title: TitleID
    public var preparation: InstallState.Preparation

    public init(title: TitleID, preparation: InstallState.Preparation) {
        self.title = title
        self.preparation = preparation
    }
}

/// A game on this device from "not prepared" to "playable": requests, downloads, verification,
/// the atomic switch, the kept fallback and deletion. Follows the library's play choice and the
/// per-device install intent; each concrete request is fixed once sent.
public protocol Installer: Sendable {
    func state(of title: TitleID) async -> InstallState
    func states() async -> [InstallState]
    /// Records that `device` (this one when nil) should have the game, and starts preparing it here.
    func prepare(_ title: TitleID, on device: DeviceRef?) async throws(Reason)
    func cancel(_ title: TitleID) async
    /// Lets the game's download continue through a relay (`BuildServiceClient.allowRelay`).
    func allowRelay(_ title: TitleID) async
    /// Deletes the game on this device and withdraws this device's intent.
    func delete(_ title: TitleID) async throws(Reason)
    /// Checks every installed chunk against its digest; damaged chunks are fetched again.
    func verify(_ title: TitleID) async throws(Reason)
    /// Goes back to the fallback build, while the current one has not yet played once, and makes
    /// the choice it was made from the game's choice again, so it isn't offered as an update.
    func rollBack(_ title: TitleID) async throws(Reason)
    /// The play-sessions module reports a build's first launch; a playable one drops the fallback.
    func firstLaunchEnded(_ title: TitleID, request: BuildRequestID, playable: Bool) async
    /// What could be deleted to make room, largest first. A not-enough-space failure carries
    /// `needed` and `available` bytes in its details.
    func reclaimable() async -> [Reclaimable]
    func reclaim(_ item: Reclaimable) async throws(Reason)
    /// Why the game can't launch right now, or `.available`.
    func launchAvailability(of title: TitleID) async -> Availability
    /// Titles whose install state changed: the build, the step of its preparation, or what blocks
    /// it. How far a step is comes from `progress()` instead.
    func changes() -> AsyncStream<TitleID>
    /// Every preparation as it moves, in order, the start of each step included.
    func progress() -> AsyncStream<InstallProgress>
}
