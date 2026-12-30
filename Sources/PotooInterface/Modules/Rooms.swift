import Foundation

/// Who may enter a friend room with its ticket.
public enum RoomAccess: String, Codable, Hashable, Sendable {
    /// Friends see the room in the host's status and join with one tap; the default, because
    /// rooms exist to play with friends.
    case allFriends
    /// Only people holding an invite or a link get in, friends or not.
    case inviteOnly
}

/// The chat a room invite goes into: one with a friend, or a group the player is in, whose
/// members all get it.
public enum InviteChat: Hashable, Sendable {
    case person(PersonRef)
    case group(GroupRef)
}

/// What a host chooses when opening a room.
public struct RoomSpec: Hashable, Sendable {
    public var title: TitleID
    public var gameName: String
    public var compatibility: RoomCompatibility
    /// Official services the game needs; the room server runs only when this isn't empty.
    public var services: Set<OnlineService>
    public var capacity: Int
    public var access: RoomAccess

    public init(title: TitleID, gameName: String, compatibility: RoomCompatibility, services: Set<OnlineService> = [], capacity: Int, access: RoomAccess = .allFriends) {
        self.title = title
        self.gameName = gameName
        self.compatibility = compatibility
        self.services = services
        self.capacity = capacity
        self.access = access
    }
}

/// A public room as a listing shows it.
public struct PublicRoomListing: Hashable, Sendable {
    /// Burrow's id for the listing; hiding a room locally filters on it.
    public var id: String
    public var details: PublicRoomDetails

    public init(id: String, details: PublicRoomDetails) {
        self.id = id
        self.details = details
    }
}

/// Someone asking to enter a public room; the host approves or denies each one.
public struct JoinRequest: Hashable, Sendable {
    public var id: UUID
    /// The temporary identity the guest uses in this room only.
    public var guest: PersonRef
    public var requested: Date

    public init(id: UUID = UUID(), guest: PersonRef, requested: Date) {
        self.id = id
        self.guest = guest
        self.requested = requested
    }
}

/// What a device asks for when it takes a seat.
public struct SeatRequest: Hashable, Sendable {
    /// The game this device plays there, which may be one that plays with the room's. It stays
    /// on this device.
    public var title: TitleID
    public var userSlot: UserSlot
    /// From the engine runtime (`EngineRuntime.onlineAccount`), so every seat lists the account
    /// the game really signs in with.
    public var account: String
    /// The name other players' games show.
    public var name: String
    public var compatibility: RoomCompatibility

    public init(title: TitleID, userSlot: UserSlot, account: String, name: String, compatibility: RoomCompatibility) {
        self.title = title
        self.userSlot = userSlot
        self.account = account
        self.name = name
        self.compatibility = compatibility
    }
}

public struct RoomState: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case friends
        /// Run under a temporary identity from the start; cannot become a friend room.
        case `public`
    }

    /// What only the host of a room knows and decides.
    public struct Hosting: Hashable, Sendable {
        /// Who may enter; nil in a public room, whose host lets in each guest.
        public var access: RoomAccess?
        /// The current pass, for invites and links; nil in a public room.
        public var pass: RoomPass?
        /// Join requests waiting for the host of a public room.
        public var requests: [JoinRequest]

        public init(access: RoomAccess?, pass: RoomPass? = nil, requests: [JoinRequest] = []) {
            self.access = access
            self.pass = pass
            self.requests = requests
        }
    }

    public var id: RoomRef
    public var host: PersonRef
    public var title: TitleID
    /// The game this device plays there: the room's, or one that plays with it.
    public var ownTitle: TitleID
    public var gameName: String
    public var compatibility: RoomCompatibility
    public var services: Set<OnlineService>
    /// Nil for a guest until the host said it.
    public var capacity: Int?
    public var kind: Kind
    public var seats: SeatTable
    /// This device's seat in `seats`, once it has one.
    public var seat: Int?
    /// The seats whose game is connected to the room now; the others sit and wait.
    public var playing: Set<Int>
    /// The seats that are in the room's voice now.
    public var talkers: Set<Int> = []
    public var isClosed: Bool
    /// Nil for a guest.
    public var hosting: Hosting?

    public var isHost: Bool { hosting != nil }
    /// Whether this device sits in the room, which is open.
    public var isSeated: Bool { !isClosed && (isHost || seat != nil) }

    public init(id: RoomRef, host: PersonRef, title: TitleID, ownTitle: TitleID? = nil, gameName: String, compatibility: RoomCompatibility, services: Set<OnlineService> = [], capacity: Int? = nil, kind: Kind, seats: SeatTable, seat: Int? = nil, playing: Set<Int> = [], isClosed: Bool = false, hosting: Hosting? = nil) {
        self.id = id
        self.host = host
        self.title = title
        self.ownTitle = ownTitle ?? title
        self.gameName = gameName
        self.compatibility = compatibility
        self.services = services
        self.capacity = capacity
        self.kind = kind
        self.seats = seats
        self.seat = seat
        self.playing = playing
        self.isClosed = isClosed
        self.hosting = hosting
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

    /// How this device reaches another seat now: straight to its device, or through a relay.
    public struct Link: Hashable, Sendable {
        public enum Route: Hashable, Sendable {
            case direct
            case relay
        }

        public var seat: Int
        public var route: Route
        public var latency: Duration?

        public init(seat: Int, route: Route, latency: Duration? = nil) {
            self.seat = seat
            self.route = route
            self.latency = latency
        }
    }

    public var room: RoomRef
    public var seatsVersion: Int
    public var entered: Bool
    /// Nil for games without a room server.
    public var matched: Bool?
    public var flows: [Flow]
    /// One per other seat this device has a path to, by seat number.
    public var links: [Link]
    public var errors: [String]

    public init(room: RoomRef, seatsVersion: Int, entered: Bool, matched: Bool? = nil, flows: [Flow] = [], links: [Link] = [], errors: [String] = []) {
        self.room = room
        self.seatsVersion = seatsVersion
        self.entered = entered
        self.matched = matched
        self.flows = flows
        self.links = links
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
    case state(RoomRef)
    case diagnostics(RoomRef)
    case chat(RoomRef)
    case publicRooms
    case friendRooms
    case closed(RoomRef)
}

/// A friend's all-friends room that can be joined now, from the friend's "playing" status.
/// Whether this device's build fits is the caller's comparison of `pass.compatibility` with
/// `PlaySessions.compatibility(of:)`.
public struct FriendRoom: Hashable, Sendable {
    public var host: PersonRef
    public var pass: RoomPass
    public var phase: RoomStatus.Phase
    public var players: Int
    public var capacity: Int
    public var since: Date

    public init(host: PersonRef, pass: RoomPass, phase: RoomStatus.Phase, players: Int, capacity: Int, since: Date) {
        self.host = host
        self.pass = pass
        self.phase = phase
        self.players = players
        self.capacity = capacity
        self.since = since
    }
}

/// Rooms: friend rooms (all friends or invite only) and public rooms, seats, the virtual network
/// and the room server. Entry is a valid ticket plus a real identity; only public rooms ask the
/// host. The host writes the seat table; members only read it.
public protocol Rooms: Sendable {
    /// Opens a friend room, all friends by default, with the host in its first seat from the
    /// start (`PlaySessions.seat(for:in:)`); the seat is theirs until the room closes, whether
    /// or not their game runs. A device is in one room at a time: this fails with
    /// `.hostingRoom`, naming it, while it hosts one, and with `.gameRunning` while its game
    /// plays in another; a room it only sits in is left once this one is open.
    func open(_ spec: RoomSpec, as host: SeatRequest) async throws(Reason) -> RoomState
    /// Opens a public room under a temporary identity, relayed only. `consented` records that
    /// the host accepted what playing with strangers reveals; without it this fails. One room at
    /// a time, like `open`.
    func openPublic(_ spec: RoomSpec, as host: SeatRequest, consented: Bool) async throws(Reason) -> RoomState
    /// Switches a friend room between all friends and invite only.
    func setAccess(_ access: RoomAccess, of room: RoomRef) async throws(Reason)
    /// Voids the room's ticket and returns a new pass (the UI's "Get New Link"); people already
    /// inside stay, old invites and links stop working.
    func renewTicket(of room: RoomRef) async throws(Reason) -> RoomPass
    func setCapacity(_ capacity: Int, of room: RoomRef) async throws(Reason)
    /// Sends an invite message into a friend's chat or a group's and returns its content; works
    /// in both friend room modes.
    func invite(_ chat: InviteChat, to room: RoomRef) async throws(Reason) -> RoomInvite
    /// Whether a pass can still be used, with the reason if not (expired, closed, full, void).
    func availability(of pass: RoomPass) async -> Availability
    /// Public rooms listed for a game and the ones it plays with, without the ones hidden on
    /// this device.
    func publicRooms(title: TitleID, compatibility: RoomCompatibility) async -> [PublicRoomListing]
    /// Friends' rooms open now, for every game, newest first. The library, the Play panel, a
    /// friend's row and invite cards all ask here; which of them a game can join is
    /// `RoomCompatibility`'s answer, since friends may play another game that plays with it.
    func friendRooms() async -> [FriendRoom]
    /// Hides a public room on this device only.
    func hide(_ listing: PublicRoomListing) async
    func approve(_ request: JoinRequest, in room: RoomRef) async throws(Reason)
    func deny(_ request: JoinRequest, in room: RoomRef) async throws(Reason)
    /// Takes a seat in someone's room and keeps it until this device leaves or drops out,
    /// whether or not a game runs. Friend rooms seat anyone with a valid ticket and a matching
    /// build; public rooms wait for the host's approval. One room at a time, like `open`; for a
    /// room this device already sits in, this is only its state.
    func enter(_ entry: RoomEntry, as request: SeatRequest) async throws(Reason) -> RoomState
    /// What a game needs to play in the room from the seat this device has there, once the build
    /// that starts still fits the room.
    func online(in room: RoomRef, with compatibility: RoomCompatibility) async throws(Reason) -> OnlineParameters
    /// Connects a running session to the room and returns once packets and seat tables flow;
    /// they keep flowing until the session ends, and the seat stays.
    func attach(_ session: any EngineSession, to room: RoomRef) async throws(Reason)
    func leave(_ room: RoomRef) async
    /// Removes a seat (kick); the person can come back only with a ticket they still hold,
    /// so a host who wants them out for good renews the ticket or blocks them.
    func remove(seat: Int, from room: RoomRef) async throws(Reason)
    /// Whether nobody in the room hears the person in a seat, or they may be heard again.
    func silence(seat: Int, _ isSilenced: Bool, in room: RoomRef) async throws(Reason)
    /// Blocks the person in a seat on this device: the host's room refuses them from now on,
    /// and a member stops receiving their traffic.
    func block(seat: Int, in room: RoomRef) async throws(Reason)
    func close(_ room: RoomRef) async
    /// The rooms this device is in now, hosted or joined, open or closing.
    func joined() async -> [RoomRef]
    func state(of room: RoomRef) async -> RoomState?
    func diagnostics(of room: RoomRef) async -> RoomDiagnostics?
    /// The room's chat: everyone with a seat reads and writes it, whoever comes in later reads
    /// the lines kept so far, and nothing of it is stored anywhere. Nil once this device is out.
    func chat(of room: RoomRef) async -> RoomChat?
    /// Says something to everyone in the room. A guest's line shows as sending until the host
    /// took it. `malformed` when empty, `tooLarge` past `RoomLine.Body.textBytes`, `busy` when
    /// the host itself says too much at once.
    func say(_ body: RoomLine.Body, in room: RoomRef) async throws(Reason)
    /// Tries a failed line once more, by its id; the host never takes one line twice.
    func sayAgain(_ line: UUID, in room: RoomRef) async throws(Reason)
    func markChatRead(in room: RoomRef) async
    func changes() -> AsyncStream<RoomChange>
}

extension Rooms {
    /// The open room this device hosts, if any.
    public func hosted() async -> RoomState? {
        for room in await joined() {
            if let state = await state(of: room), state.isHost, !state.isClosed { return state }
        }
        return nil
    }

    /// The open room this device sits in, hosted or joined, if any.
    public func seated() async -> RoomState? {
        for room in await joined() {
            if let state = await state(of: room), state.isSeated { return state }
        }
        return nil
    }
}
