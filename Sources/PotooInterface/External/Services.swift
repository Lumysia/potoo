import Foundation

/// What a room server needs to run for one room.
public struct RoomServerConfiguration: Hashable, Sendable {
    public var room: RoomRef
    public var title: TitleID
    public var services: Set<OnlineService>

    public init(room: RoomRef, title: TitleID, services: Set<OnlineService>) {
        self.room = room
        self.title = title
        self.services = services
    }
}

/// A diagnostic line from the room server: game session numbers, search criteria and counts,
/// never players, contents or keys.
public struct RoomServerLog: Hashable, Sendable {
    public var at: Date
    public var event: String

    public init(at: Date, event: String) {
        self.at = at
        self.event = event
    }
}

/// A player's record on the room server that outlives the room: a score, a board entry, a
/// stored document. The key and value are the server's own, for one game; the app stores and
/// returns them unread.
public struct KeptRecord: Codable, Hashable, Sendable {
    /// The account (`Seat.account`) of the player it belongs to.
    public var account: String
    public var key: String
    /// Nil when the record is gone.
    public var value: Data?

    public init(account: String, key: String, value: Data?) {
        self.account = account
        self.key = key
        self.value = value
    }
}

/// The score in a `KeptRecord`: which of the game's boards it is on and what the server knows
/// of it.
public struct RecordedScore: Hashable, Sendable {
    /// The same for one board on every device and in every room.
    public var board: String
    /// What the game calls the board; games send no title.
    public var name: String
    public var value: Int64
    /// Nil when the game doesn't say which end wins.
    public var order: ScoreOrder?
    public var made: Date?

    public init(board: String, name: String, value: Int64, order: ScoreOrder? = nil, made: Date? = nil) {
        self.board = board
        self.name = name
        self.value = value
        self.order = order
        self.made = made
    }
}

/// A player as a room server knows them.
public enum RoomServerPlayer: Hashable, Sendable {
    /// By the account their game signs in with (`Seat.account`).
    case account(String)
    /// By their seat's address, for a game that has no accounts.
    case address(LANAddress)
}

/// The game's official online services, played on the host's device for one room at a time,
/// and the answers every member's device gives its own game (`responder`). Only one server can
/// run per process; on iOS it starts before the game. The server trusts whoever reaches it:
/// only room members can.
public protocol RoomServer: Sendable {
    /// The services it plays.
    var services: Set<OnlineService> { get }
    /// Starts for a room; fails with `busy` while another room's server runs.
    func start(_ configuration: RoomServerConfiguration) async throws(Reason)
    func stop() async
    func isRunning() async -> Bool
    /// A connection to the running server, for a game's stream to the server's address;
    /// `roomServerNotRunning` without one, `notFound` for a port it doesn't serve. The room says
    /// which seat `from` is, so a server never has to believe what the game says about it.
    func connect(from: LANEndpoint, port: UInt16) async throws(Reason) -> any LANStream
    /// The NAT check and relay answers for the game on `lan`, made once per session, for the
    /// `services` its room runs. Others' packets aren't its to answer.
    func responder(for lan: LANPlan, services: Set<OnlineService>) -> any LANResponder
    /// The players whose games share a game session on the running server with another player;
    /// empty when none runs.
    func matched() async -> Set<RoomServerPlayer>
    /// Gives the running server records kept from earlier rooms of the same game, so its boards
    /// and stored data hold them again; a record it can't read is skipped, and none is told
    /// back through `kept`.
    func keep(_ records: [KeptRecord]) async
    /// Every change the games make to a kept record while a server runs, under the account
    /// that owns it.
    func kept() -> AsyncStream<KeptRecord>
    /// The score a kept record holds, server running or not; nil for any other record.
    func score(in record: KeptRecord) -> RecordedScore?
    /// Whether the boards the running server answers this account with hold only its own
    /// scores; every account sees everyone's until told otherwise.
    func showOwnScoresOnly(_ ownOnly: Bool, account: String) async
    /// The accounts of this account's friends, replacing those told before: a game's search for
    /// friends' uploads then finds only theirs, and until told, everyone's.
    func setFriends(_ friends: Set<String>, of account: String) async
    func logs() -> AsyncStream<RoomServerLog>
}

/// Whether cloud saves can work right now.
public enum SaveCloudStatus: Hashable, Sendable {
    case available
    case signedOut
    case unavailable(Reason)

    /// Why saves can't be synced now.
    public var trouble: Reason? {
        switch self {
        case .available: nil
        case .signedOut: .cloudUnavailable.with(["step": "account"])
        case .unavailable(let reason): reason
        }
    }
}

/// The place a player's saves sync with, iCloud or a folder of theirs: a folder per game.
/// The engine's own save sync reads and writes the files and reports on them; this protocol
/// never looks inside, so no engine's file names or formats reach it.
public protocol SaveCloud: Sendable {
    func status() async -> SaveCloudStatus
    /// The games it holds anything of.
    func titles() async throws(Reason) -> Set<TitleID>
    /// The folders the engine syncs a game's saves with: one for the players' own, and one of
    /// `device`'s for the device's, which a player without an identity has none of.
    func place(of title: TitleID, people: [UserSlot: PersonRef], device: PersonRef?) async throws(Reason) -> SaveCloudPlace
    /// Makes sure the place's files are on this device (the cloud may keep only placeholders).
    func download(_ title: TitleID, at place: SaveCloudPlace) async throws(Reason)
    /// The history of `owner`'s save as merged from every device's lineage file in the folder; it
    /// may arrive later than the save itself. The entries name `part`, the save's place here.
    func lineage(of title: TitleID, owner: SaveOwner, as part: SavePart) async throws(Reason) -> SaveLineage
    /// Appends to the lineage file of `device`, which is this one, also when the entries are another
    /// device's: two devices never write one file. Written locally at once, synced later. Those that
    /// are there already aren't added again.
    func append(_ entries: [SaveLineageEntry], of title: TitleID, owner: SaveOwner, by device: DeviceRef) async throws(Reason)
    /// Takes what can't be read out of the lineage file of `device`. Only that device asks for it,
    /// since it alone can append again what was lost.
    func mend(_ title: TitleID, by device: DeviceRef) async throws(Reason)
    /// What this cloud holds of a game from before saves were separate, brought to this device;
    /// nil when there is nothing. It is only ever read.
    func jointSaves(of title: TitleID) async throws(Reason) -> JointCloudSaves?
    /// The device's save this cloud holds from before it had an owner, brought to this device; nil
    /// when there is none. It is only ever read.
    func unownedDeviceSave(of title: TitleID) async throws(Reason) -> UnownedCloudSave?
    /// Games whose cloud folder changed.
    func changes() -> AsyncStream<TitleID>
}

extension SaveCloud {
    public func append(_ entry: SaveLineageEntry, owner: SaveOwner, by device: DeviceRef) async throws(Reason) {
        try await append([entry], of: entry.title, owner: owner, by: device)
    }
}

/// Writes this device's part of a game's save history. A session's saves are sent while the app may be closed, so it needs no more than the game's cloud folder.
public protocol SaveHistoryWriter: Sendable {
    /// Adds nothing when the same entry is there already.
    func append(_ entry: SaveLineageEntry, owner: SaveOwner, by device: DeviceRef, in folder: URL) async throws(Reason)
}

/// A device's save in the cloud from before it had an owner: its folder, and its history.
public struct UnownedCloudSave: Hashable, Sendable {
    public var folder: URL
    public var history: [SaveLineageEntry]

    public init(folder: URL, history: [SaveLineageEntry]) {
        self.folder = folder
        self.history = history
    }
}

/// A game's cloud folder from before saves were separate, and the history kept in it.
public struct JointCloudSaves: Hashable, Sendable {
    public var folder: URL
    public var history: [SaveLineageEntry]

    public init(folder: URL, history: [SaveLineageEntry]) {
        self.folder = folder
        self.history = history
    }
}

/// Files every device of the person's cloud account shares, the way saves travel: in the cloud
/// when it is available, on this device alone otherwise.
public protocol SharedFiles: Sendable {
    /// The folder called `name`, made if needed, to read what this device has of it: a file may be
    /// an older version, or missing when it couldn't come down in a few seconds.
    func folder(_ name: String) async throws(Reason) -> URL

    /// The folder called `name` with the newest version of every file on this device, so a change
    /// builds on what the other devices wrote; throws when that can't be had.
    func folderToChange(_ name: String) async throws(Reason) -> URL
}

/// Content laid over a game at launch: resource mods and cheats, in order.
public protocol LaunchOverlays: Sendable {
    /// What an engine has to be able to do for any of these to be laid; nil when each overlay says so itself.
    var capability: Capability? { get }
    func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay]
}

extension LaunchOverlays {
    public var capability: Capability? { nil }
}

extension CheatLibrary {
    public var capability: Capability? { .cheats }
}

extension AmiiboLibrary {
    public var capability: Capability? { .amiibo }
}
