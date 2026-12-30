import Foundation

/// Everything the engine runtime needs to start one session.
public struct SessionPlan: Hashable, Sendable {
    public var id: SessionID
    public var build: InstalledBuild
    /// The slot of the player who plays.
    public var userSlot: UserSlot
    /// Every player on this device by slot, as a console's users, so a game's own user picker
    /// and local multiplayer offer them by name and picture.
    public var users: [UserSlot: SessionUser]
    /// Resolved values of the settings delivered to the engine.
    public var settings: [SettingID: SettingValue]
    public var saves: SavePlan
    /// Resource overlays in the order they apply.
    public var overlays: [LaunchOverlay]
    public var online: OnlineParameters?
    /// The person's Burrow identity, when they have one: the game then sees a linked network
    /// account and Burrow friends even offline. Nil for a local-only profile.
    public var onlineIdentity: PersonRef?
    /// The online identity's friends as the game's friend list; empty for a local-only player.
    public var friends: [SessionFriend]
    /// Play Offline: the game gets no internet and no local wireless.
    public var offline: Bool
    /// The game's user id policy, from the title's `SavePolicy`.
    public var userIDPolicy: UserIDPolicy
    /// The upper half of the console user id (16 hex digits) this game's save already names for
    /// the player who plays, when it must stay that one on every device: Animal Crossing ties its residents to the user id
    /// in the island save, so a converted island keeps the id it was played with. Comes from the
    /// title's `SavePolicy`; nil lets `userIDPolicy` decide. The runtime ignores a malformed one.
    public var consoleUser: String?

    public init(id: SessionID = .random(), build: InstalledBuild, userSlot: UserSlot = .primary, users: [UserSlot: SessionUser] = [:], settings: [SettingID: SettingValue] = [:], saves: SavePlan, overlays: [LaunchOverlay] = [], online: OnlineParameters? = nil, onlineIdentity: PersonRef? = nil, friends: [SessionFriend] = [], offline: Bool = false, userIDPolicy: UserIDPolicy = .perDevice, consoleUser: String? = nil) {
        self.id = id
        self.build = build
        self.userSlot = userSlot
        self.users = users
        self.settings = settings
        self.saves = saves
        self.overlays = overlays
        self.online = online
        self.onlineIdentity = onlineIdentity
        self.friends = friends
        self.offline = offline
        self.userIDPolicy = userIDPolicy
        self.consoleUser = consoleUser
    }
}

/// One of the device's players as a game sees them: a console user's name and picture.
public struct SessionUser: Hashable, Sendable {
    public var name: String
    /// The player's picture as a square JPEG, when the app could draw one.
    public var picture: Data?

    public init(name: String, picture: Data? = nil) {
        self.name = name
        self.picture = picture
    }
}

/// A friend of the playing identity as the game's friend list shows them.
public struct SessionFriend: Hashable, Sendable {
    public var person: PersonRef
    public var name: String
    public var online: Bool

    public init(person: PersonRef, name: String, online: Bool) {
        self.person = person
        self.name = name
        self.online = online
    }
}

/// Which save a session starts from, decided before launch.
public enum SaveChoice: String, Codable, Hashable, Sendable {
    /// Take the cloud save, then keep syncing.
    case cloud
    /// Keep this device's save, then keep syncing.
    case local
    /// Keep this device's save and upload nothing this session.
    case offline
}

/// Whose user id a game uses on this device.
public enum UserIDPolicy: String, Codable, Hashable, Sendable {
    /// Each device its own id (the default).
    case perDevice
    /// One id that follows the person, for games whose world is shared across devices.
    case followsPerson
}

/// Which copy one of a session's saves starts from.
public struct SaveStart: Hashable, Sendable {
    public var choice: SaveChoice
    /// The cloud version the choice was made against; the engine replaces only that one, so a
    /// newer cloud save arriving meanwhile is never overwritten.
    public var against: Digest?
    /// The damaged cloud file (`SaveReport.cloudDamage`) the player agreed to replace. Without it
    /// no file that can't be read is replaced.
    public var cloudDamage: Digest?

    public init(choice: SaveChoice, against: Digest? = nil, cloudDamage: Digest? = nil) {
        self.choice = choice
        self.against = against
        self.cloudDamage = cloudDamage
    }
}

/// How a session treats saves. Whatever the plan, the runtime's save rules apply (see
/// `EngineRuntime.start`): no upload before a first frame, and saves from before it provisional.
public struct SavePlan: Hashable, Sendable {
    /// Where the playing player's save and the device's start from. A save missing here had no
    /// decision, so neither of its copies replaces the other.
    public var starts: [SavePart: SaveStart]
    /// Where the engine syncs; nil keeps every save on this device. It names the playing player
    /// and the other players whose saves need no answer; anyone else's stays here this session.
    public var cloud: SaveCloudPlace?
    /// Where the history of what this session sends goes on from; nil leaves writing it to the app.
    public var history: SaveHistoryStart?

    public init(starts: [SavePart: SaveStart], cloud: SaveCloudPlace?, history: SaveHistoryStart? = nil) {
        self.starts = starts
        self.cloud = cloud
        self.history = history
    }

    public static let localOnly = SavePlan(starts: [:], cloud: nil)
}

/// What the entries a session adds to the save history have in common, and the entry each save starts from.
public struct SaveHistoryStart: Codable, Hashable, Sendable {
    public var device: DeviceRef
    public var peer: String?
    public var entries: [SavePart: String]
    /// Entries the history doesn't have yet, which go there before any save of their part.
    public var waiting: [SaveLineageEntry]

    public init(device: DeviceRef, peer: String?, entries: [SavePart: String], waiting: [SaveLineageEntry] = []) {
        self.device = device
        self.peer = peer
        self.entries = entries
        self.waiting = waiting
    }
}

/// One version of a save, local or in the cloud.
public struct SaveVersion: Codable, Hashable, Sendable {
    public var digest: Digest
    public var modified: Date
    /// The device that wrote it, when known.
    public var device: DeviceRef?

    public init(digest: Digest, modified: Date, device: DeviceRef? = nil) {
        self.digest = digest
        self.modified = modified
        self.device = device
    }
}

/// The engine's view of one save on this device and its cloud copy. Only the engine knows its save
/// format and cloud file names, so only it can name each copy by digest; which one a session
/// starts from is decided from the save lineage, not from the engine's own sync base, which
/// can't see the cloud's server-side picks. That base (`agreed`) is the save this device last had
/// in common with the cloud, so a cloud copy that isn't it was put there by someone else.
public struct SaveReport: Hashable, Sendable {
    public var local: SaveVersion?
    public var cloud: SaveVersion?
    public var agreed: Digest?
    /// What the cloud's file for this save holds when no save can be read from it: `cloud` is nil
    /// then although the cloud isn't empty. A file that is still arriving is another one each time.
    public var cloudDamage: Digest?

    public var isCloudDamaged: Bool { cloudDamage != nil }

    public init(local: SaveVersion?, cloud: SaveVersion?, agreed: Digest? = nil, cloudDamage: Digest? = nil) {
        self.local = local
        self.cloud = cloud
        self.agreed = agreed
        self.cloudDamage = cloudDamage
    }
}

/// A save the game committed during a session.
public struct SaveCommit: Codable, Hashable, Sendable {
    public var part: SavePart
    /// The engine's commit counter for this save; snapshots are kept by it.
    public var number: Int
    public var digest: Digest
    public var at: Date

    public init(part: SavePart, number: Int, digest: Digest, at: Date) {
        self.part = part
        self.number = number
        self.digest = digest
        self.at = at
    }

    /// Whether it says where the player in `slot` is in the game: their own save or the
    /// device's, not another player's who joined.
    public func isProgress(of slot: UserSlot) -> Bool {
        part == .player(slot) || part == .device
    }

    private enum CodingKeys: String, CodingKey {
        case number, digest, at
        case part = "slot"
    }
}

public enum OverlayRoleTag: IdentifierTag {}

/// What a launch overlay replaces in the game.
public typealias OverlayRole = Identifier<OverlayRoleTag>

extension Identifier where Tag == OverlayRoleTag {
    /// Files laid over the game's data, in order.
    public static let gameFiles: OverlayRole = "game-files"
    public static let cheats: OverlayRole = "cheats"
    /// A module of code loaded beside the game; its location is the module file in its mod.
    public static let codePlugins: OverlayRole = "code-plugins"
    /// The player's amiibo collection, which the game's own amiibo menu offers to scan.
    public static let amiibo: OverlayRole = "amiibo"
    /// How that menu folds the collection. The file is absent while the collection is short.
    public static let amiiboMenu: OverlayRole = "amiibo-menu"
}

extension Identifier where Tag == OverlayRoleTag {
    /// What an engine has to be able to do to take it.
    public var capability: Capability? {
        switch self {
        case .gameFiles: .resourceMods
        case .codePlugins: .codePlugins
        case .cheats: .cheats
        case .amiibo, .amiiboMenu: .amiibo
        default: nil
        }
    }
}

/// Content laid over a game or handed to it at launch, without a rebuild.
public struct LaunchOverlay: Codable, Hashable, Sendable {
    public var entry: WorkshopEntryID
    public var role: OverlayRole
    public var location: URL
    public var needs: ModNeeds?

    public init(entry: WorkshopEntryID, role: OverlayRole, location: URL, needs: ModNeeds? = nil) {
        self.entry = entry
        self.role = role
        self.location = location
        self.needs = needs
    }
}

public enum OnlineServiceTag: IdentifierTag {}

/// An official online service a game expects, which a room server plays on the host's device.
public typealias OnlineService = Identifier<OnlineServiceTag>

extension Identifier where Tag == OnlineServiceTag {
    public static let nex: OnlineService = "nex"
    public static let npln: OnlineService = "npln"
}

/// One seat in a room: the only source of who is who for the game, the room server and matchmaking.
public struct Seat: Codable, Hashable, Sendable {
    public var number: Int
    /// The identity the seat plays under: the person in a friend room, a temporary one in a
    /// public room.
    public var person: PersonRef
    public var device: DeviceRef
    public var userSlot: UserSlot
    /// The account the game signs in with on this seat (`EngineRuntime.onlineAccount`), which
    /// every other seat's game lists as a friend in the room.
    public var account: String
    /// The name the other seats' games show for this seat.
    public var name: String

    public init(number: Int, person: PersonRef, device: DeviceRef, userSlot: UserSlot, account: String, name: String) {
        self.number = number
        self.person = person
        self.device = device
        self.userSlot = userSlot
        self.account = account
        self.name = name
    }
}

/// The host's versioned seat table; members only read it.
public struct SeatTable: Codable, Hashable, Sendable {
    public var room: RoomRef
    public var version: Int
    public var seats: [Seat]

    public init(room: RoomRef, version: Int, seats: [Seat]) {
        self.room = room
        self.version = version
        self.seats = seats
    }

    public func seat(of device: DeviceRef) -> Seat? {
        seats.first { $0.device == device }
    }

    public func seat(_ number: Int) -> Seat? {
        seats.first { $0.number == number }
    }
}

/// What a session needs to play in a room.
public struct OnlineParameters: Codable, Hashable, Sendable {
    public var seat: Int
    public var seats: SeatTable
    /// Services the host's room server plays; empty for local-wireless games.
    public var services: Set<OnlineService>
    /// The session's place on the room's virtual LAN.
    public var lan: LANPlan

    public init(seat: Int, seats: SeatTable, services: Set<OnlineService> = [], lan: LANPlan) {
        self.seat = seat
        self.seats = seats
        self.services = services
        self.lan = lan
    }

    /// This session's own seat.
    public var mine: Seat? { seats.seat(seat) }
}

/// How a session ended.
public enum SessionOutcome: Codable, Hashable, Sendable {
    case exited
    case crashed(Reason?)
    case gpuReclaimed
    /// Failed before its first frame; such a session counts no play time.
    case launchFailed(Reason)
    /// Ended without a word (the system killed it); settled from the last evidence.
    case killed

    /// The game failed rather than being left: a failed launch, a crash or the GPU taken away.
    /// Only such an end before a new build's first frame rolls the build back; a player quitting
    /// during shader preparation does not, nor does a mod that isn't made for the build.
    public var failedToRun: Bool {
        switch self {
        case .launchFailed(let reason): reason.code != Reason.modDoesNotFit.code
        case .crashed, .gpuReclaimed: true
        case .exited, .killed: false
        }
    }
}

/// What comes out of a running session.
public enum EngineEvent: Hashable, Sendable {
    case started(Date)
    /// The first frame: the session is confirmed playable.
    case playable(Date)
    case saveCommitted(SaveCommit)
    case ended(SessionOutcome, Date)
}

/// The in-game overlay over a running session.
public enum OverlayState: Hashable, Sendable {
    case hidden
    /// The overlay takes the input; `suspendsGame` also stops the game while it shows, as a
    /// console's home menu does, instead of letting it run on.
    case shown(suspendsGame: Bool)

    /// The overlay shown over a session: a game played alone is suspended, as a console's home
    /// menu suspends it; a game in a room keeps running, so the others aren't held up.
    public static func shown(over session: ActiveSession) -> OverlayState {
        .shown(suspendsGame: session.room == nil)
    }
}

/// What goes into a running session.
public enum EngineCommand: Hashable, Sendable {
    /// A new version of the room's seat table, so the game's friend list follows who is in.
    case seats(SeatTable)
    /// The playing identity's friends changed (added, removed, renamed, came online or went).
    case friends([SessionFriend])
    /// The in-game overlay comes or goes.
    case overlay(OverlayState)
    /// Saves a picture of the next frame, without the overlay or touch controls.
    case screenshot
    /// Puts the amiibo in a dump file on the game's reader, as holding a figure to it does.
    case scanAmiibo(URL)
    /// Changes one engine setting in the running game; only the ones `liveSettings()` names.
    case setting(SettingID, SettingValue)
    /// The game's cheats changed on disk (one added, edited or removed): read them again.
    case cheatsChanged
    /// Puts the game's window in front of the app's, where the player left it.
    case bringForward
    /// A call uses the microphone (true), so the game leaves the audio session to the app, or it
    /// no longer does (false), and the game sets the session up for itself again.
    case leaveSound(Bool)
    /// What someone who plays along from another device holds, or nil once they are gone. Guests
    /// are numbered from 1, each a player of their own beside those on this device.
    case guest(Int, PadState?)
    case stop
}

/// What a runtime still knows about a session that was never settled, read at app start.
public struct SessionEvidence: Codable, Hashable, Sendable {
    public var session: SessionID
    public var title: TitleID
    public var gameBuild: GameBuildID
    public var started: Date
    public var playable: Date?
    /// The latest moment the session was known to be running (heartbeat or live connection).
    public var lastEvidence: Date
    public var ended: Date?
    public var outcome: SessionOutcome?
    public var commits: [SaveCommit]
    /// The install request of the build that ran, so a failure found later rolls back that build
    /// and not one installed since.
    public var buildRequest: BuildRequestID

    public init(session: SessionID, title: TitleID, gameBuild: GameBuildID, buildRequest: BuildRequestID, started: Date, playable: Date? = nil, lastEvidence: Date, ended: Date? = nil, outcome: SessionOutcome? = nil, commits: [SaveCommit] = []) {
        self.session = session
        self.title = title
        self.gameBuild = gameBuild
        self.buildRequest = buildRequest
        self.started = started
        self.playable = playable
        self.lastEvidence = lastEvidence
        self.ended = ended
        self.outcome = outcome
        self.commits = commits
    }
}
