import Foundation

/// What a room server needs to run for one room.
public struct RoomServerConfiguration: Hashable, Sendable {
    public var room: RoomID
    public var title: TitleID
    public var services: Set<OnlineService>
    public var seats: SeatTable

    public init(room: RoomID, title: TitleID, services: Set<OnlineService>, seats: SeatTable) {
        self.room = room
        self.title = title
        self.services = services
        self.seats = seats
    }
}

/// A diagnostic line from the room server: ids, counts and errors, never contents or keys.
public struct RoomServerLog: Hashable, Sendable {
    public var at: Date
    public var seat: Int?
    public var event: String

    public init(at: Date, seat: Int? = nil, event: String) {
        self.at = at
        self.seat = seat
        self.event = event
    }
}

/// The game's official online service, played on the host's device for one room at a time.
/// Only one instance can run per process; on iOS it starts before the game.
public protocol RoomServer: Sendable {
    /// Starts for a room; fails with `.busy` while another room's server runs.
    func start(_ configuration: RoomServerConfiguration) async throws(Reason)
    /// Hands the server a new seat table version.
    func update(_ seats: SeatTable) async throws(Reason)
    func stop() async
    func isRunning() async -> Bool
    func logs() -> AsyncStream<RoomServerLog>
}

/// Whether cloud saves can work right now.
public enum SaveCloudStatus: Hashable, Sendable {
    /// Available under an account, named by an opaque id so two devices can compare accounts.
    case available(account: String)
    case signedOut
    case unavailable(Reason)
}

/// The cloud store for saves (iCloud on Apple devices). The engine's own save sync writes to
/// the folder; this protocol reports on the cloud side and resolves its conflicts.
public protocol SaveCloud: Sendable {
    func status() async -> SaveCloudStatus
    /// The folder the engine syncs a game's saves with.
    func folder(of title: TitleID) async throws(Reason) -> URL
    /// The cloud's current save of a slot, downloaded and ready; nil when the cloud has none.
    func latest(of title: TitleID, slot: UserSlot) async throws(Reason) -> SaveVersion?
    /// Conflicting versions the cloud keeps for a slot, if any.
    func conflicts(of title: TitleID, slot: UserSlot) async throws(Reason) -> [SaveVersion]
    /// Keeps one version as current; the others stay retrievable as backups.
    func keep(_ version: SaveVersion, of title: TitleID, slot: UserSlot) async throws(Reason)
    /// Games whose cloud saves changed.
    func changes() -> AsyncStream<TitleID>
}

/// Content laid over a game at launch: resource mods and cheats, in order.
public protocol LaunchOverlays: Sendable {
    func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay]
}
