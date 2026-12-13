import Foundation

/// What a host chooses when opening a room.
public struct RoomSpec: Hashable, Sendable {
    public var title: TitleID
    public var gameName: String
    public var compatibility: RoomCompatibility
    /// Official services the game needs; the room server runs only when this isn't empty.
    public var services: Set<OnlineService>
    public var capacity: Int
    /// Puts the room ticket into the host's "playing" status so friends can ask to join uninvited.
    public var openToFriends: Bool

    public init(title: TitleID, gameName: String, compatibility: RoomCompatibility, services: Set<OnlineService> = [], capacity: Int, openToFriends: Bool = false) {
        self.title = title
        self.gameName = gameName
        self.compatibility = compatibility
        self.services = services
        self.capacity = capacity
        self.openToFriends = openToFriends
    }
}

/// What a device asks for when it takes a seat.
public struct SeatRequest: Hashable, Sendable {
    public var userSlot: UserSlot
    public var accounts: [OnlineAccount]
    public var compatibility: RoomCompatibility

    public init(userSlot: UserSlot, accounts: [OnlineAccount], compatibility: RoomCompatibility) {
        self.userSlot = userSlot
        self.accounts = accounts
        self.compatibility = compatibility
    }
}

public struct RoomState: Hashable, Sendable {
    public var id: RoomID
    public var host: PersonID
    public var spec: RoomSpec
    public var seats: SeatTable
    public var isHost: Bool
    public var isClosed: Bool

    public init(id: RoomID, host: PersonID, spec: RoomSpec, seats: SeatTable, isHost: Bool, isClosed: Bool = false) {
        self.id = id
        self.host = host
        self.spec = spec
        self.seats = seats
        self.isHost = isHost
        self.isClosed = isClosed
    }
}

/// Online diagnostics in three stages, recorded under one room id and seat table version:
/// entered (Burrow connected), matched (the game found its session on the room server), and
/// packets both ways (every seat heard from every other). Counts only, never contents.
public struct RoomDiagnostics: Hashable, Sendable {
    public struct Flow: Hashable, Sendable {
        public var from: Int
        public var to: Int
        public var packets: Int

        public init(from: Int, to: Int, packets: Int) {
            self.from = from
            self.to = to
            self.packets = packets
        }
    }

    public var room: RoomID
    public var seatsVersion: Int
    public var entered: Bool
    /// Nil for games without a room server.
    public var matched: Bool?
    public var flows: [Flow]
    public var errors: [String]

    public init(room: RoomID, seatsVersion: Int, entered: Bool, matched: Bool? = nil, flows: [Flow] = [], errors: [String] = []) {
        self.room = room
        self.seatsVersion = seatsVersion
        self.entered = entered
        self.matched = matched
        self.flows = flows
        self.errors = errors
    }

    /// Seat pairs that have not heard from each other yet.
    public func silentPairs(among seats: [Int]) -> [(from: Int, to: Int)] {
        let heard = Set(flows.filter { $0.packets > 0 }.map { [$0.from, $0.to] })
        return seats.flatMap { from in seats.filter { $0 != from }.map { (from: from, to: $0) } }
            .filter { !heard.contains([$0.from, $0.to]) }
    }
}

public enum RoomChange: Hashable, Sendable {
    case state(RoomID)
    case diagnostics(RoomID)
    case closed(RoomID)
}

/// Rooms: opening, inviting, seats, the virtual network and the room server. The host writes
/// the seat table; members only read it.
public protocol Rooms: Sendable {
    func open(_ spec: RoomSpec) async throws(Reason) -> RoomState
    /// Sends an invite message to a friend and returns its content.
    func invite(_ person: PersonID, to room: RoomID) async throws(Reason) -> RoomInvite
    /// Whether an invite can still be used, with the reason if not (expired, closed, full).
    func availability(of invite: RoomInvite) async -> Availability
    /// Takes a seat, after the launch has settled install and saves. The host checks friendship,
    /// ticket and compatibility, then publishes a new seat table.
    func enter(_ entry: RoomEntry, as request: SeatRequest) async throws(Reason) -> OnlineParameters
    /// Connects a running session to the room and returns once packets and seat tables flow;
    /// they keep flowing until the session ends, and then a member's seat is freed.
    func attach(_ session: any EngineSession, to room: RoomID) async
    func leave(_ room: RoomID) async
    func remove(seat: Int, from room: RoomID) async throws(Reason)
    func close(_ room: RoomID) async
    func state(of room: RoomID) async -> RoomState?
    func diagnostics(of room: RoomID) async -> RoomDiagnostics?
    func changes() -> AsyncStream<RoomChange>
}
