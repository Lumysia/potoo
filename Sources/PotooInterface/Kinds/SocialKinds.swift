import Foundation

/// What lets a person into a friend room: the room, Burrow's ticket bytes, and what the
/// person's build must match. It comes from an invite message, from a friend's "playing" status
/// (with the ticket Burrow adds there for an all-friends room), or from a room link.
public struct RoomPass: Codable, Hashable, Sendable {
    public var room: RoomID
    public var ticket: Data
    public var title: TitleID
    public var gameName: String
    public var compatibility: RoomCompatibility

    public init(room: RoomID, ticket: Data, title: TitleID, gameName: String, compatibility: RoomCompatibility) {
        self.room = room
        self.ticket = ticket
        self.title = title
        self.gameName = gameName
        self.compatibility = compatibility
    }

    /// The pass for a friend's room seen in their status, with the ticket Burrow carries there.
    public init?(status: PlayingStatus, ticket: Data) {
        guard let room = status.room else { return nil }
        self.init(room: room.id, ticket: ticket, title: status.title, gameName: status.gameName, compatibility: room.compatibility)
    }

    public static let linkScheme = "potoo"

    /// A link anyone holding it can join with, as the host's "Get New Link" shares it.
    public func link() throws(Reason) -> URL {
        let payload = try Wire.encode(self).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        guard let url = URL(string: "\(Self.linkScheme)://join/\(payload)") else { throw .malformed }
        return url
    }

    public init(link: URL) throws(Reason) {
        guard link.scheme == Self.linkScheme, link.host == "join" else { throw .malformed }
        var payload = link.lastPathComponent.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload) else { throw .malformed }
        self = try Wire.decode(RoomPass.self, from: data)
    }
}

/// Message inviting someone into a room; also the card in chat and the notification's content.
/// The host edits the message as the room fills or closes, so every copy shows the same state.
public struct RoomInvite: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.room-invite", version: 1, category: .message, retention: .days(30))

    public enum State: Codable, Hashable, Sendable {
        case open(players: Int, capacity: Int)
        case full
        case closed
    }

    public var pass: RoomPass
    public var expires: Date
    public var state: State

    public init(pass: RoomPass, expires: Date, state: State) {
        self.pass = pass
        self.expires = expires
        self.state = state
    }
}

/// What must be the same on every seat of a room.
public struct RoomCompatibility: Codable, Hashable, Sendable {
    public var engineCommit: String
    public var gameBuild: GameBuildID
    /// A digest over the mods that change gameplay; nil when there are none.
    public var gameplayMods: Digest?

    public init(engineCommit: String, gameBuild: GameBuildID, gameplayMods: Digest? = nil) {
        self.engineCommit = engineCommit
        self.gameBuild = gameBuild
        self.gameplayMods = gameplayMods
    }
}

/// Status a device publishes while a session plays. What is played and the room it is in are
/// here; the ticket is not: Burrow adds it to the status of an all-friends room by itself and
/// leaves it out for invite-only rooms and while the person hides from friends.
public struct PlayingStatus: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.playing", version: 1, category: .status(.ownAndFriends, expiry: .seconds(60)))

    public struct Room: Codable, Hashable, Sendable {
        public var id: RoomID
        public var compatibility: RoomCompatibility
        public var players: Int
        public var capacity: Int

        public init(id: RoomID, compatibility: RoomCompatibility, players: Int, capacity: Int) {
            self.id = id
            self.compatibility = compatibility
            self.players = players
            self.capacity = capacity
        }
    }

    public var title: TitleID
    public var gameName: String
    public var since: Date
    public var room: Room?

    public init(title: TitleID, gameName: String, since: Date, room: Room? = nil) {
        self.title = title
        self.gameName = gameName
        self.since = since
        self.room = room
    }
}

/// What a public room's listing says, carried as the app's bytes in Burrow's public room
/// announcement: at most `maximumBytes`, so the announcement also fits the DHT.
public struct PublicRoomDetails: Codable, Hashable, Sendable {
    public static let maximumBytes = 750

    public var title: TitleID
    public var gameName: String
    public var compatibility: RoomCompatibility
    public var openSeats: Int

    public init(title: TitleID, gameName: String, compatibility: RoomCompatibility, openSeats: Int) {
        self.title = title
        self.gameName = gameName
        self.compatibility = compatibility
        self.openSeats = openSeats
    }

    /// The topic listings are found under: one per game and build, so a list shows only rooms
    /// a player's build can join.
    public static func topic(title: TitleID, gameBuild: GameBuildID) -> String {
        "potoo/\(title.rawValue)/\(gameBuild.rawValue)"
    }

    public func encoded() throws(Reason) -> Data {
        let data = try Wire.encode(self)
        guard data.count <= Self.maximumBytes else { throw Reason.tooLarge.with(["bytes": String(data.count)]) }
        return data
    }
}

/// Message sharing one unlocked achievement with friends.
public struct AchievementShare: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.achievement-share", version: 1, category: .message)

    public var title: TitleID
    public var gameName: String
    public var achievement: AchievementID
    public var name: LocalizedText
    public var unlocked: Date

    public init(title: TitleID, gameName: String, achievement: AchievementID, name: LocalizedText, unlocked: Date) {
        self.title = title
        self.gameName = gameName
        self.achievement = achievement
        self.name = name
        self.unlocked = unlocked
    }

    /// Stable for one unlock, the same as its `AchievementUnlock.recordKey`: a share sent again
    /// after recomputing carries the same id, and receivers keep one card per author and id.
    public var id: String { "\(title.rawValue)/\(achievement.rawValue)" }
}

/// Message publishing one version of a workshop entry to the author's chosen circle.
/// A newer version of the same entry replaces the older; a withdrawn entry stops spreading.
public struct WorkshopEntry: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.workshop-entry", version: 1, category: .message, maximumBytes: 256 * 1024)

    public var id: WorkshopEntryID
    public var version: Int
    public var kind: WorkshopKindID
    public var author: PersonID
    public var name: LocalizedText
    public var summary: LocalizedText
    public var games: [TitleID]
    /// The game builds it fits; empty fits every build.
    public var builds: [GameBuildID]
    public var dependencies: [WorkshopEntryID]
    /// The entry's files as Burrow file ids, in the order they apply.
    public var files: [Digest]
    /// Whether subscribers may hand the files to a build host to build with.
    public var buildingAllowed: Bool
    /// Settings the entry offers, such as variants of a resource pack.
    public var settings: [SettingDefinition]
    public var withdrawn: Bool
    public var published: Date

    public init(id: WorkshopEntryID = .random(), version: Int = 1, kind: WorkshopKindID, author: PersonID, name: LocalizedText, summary: LocalizedText = "", games: [TitleID], builds: [GameBuildID] = [], dependencies: [WorkshopEntryID] = [], files: [Digest], buildingAllowed: Bool = true, settings: [SettingDefinition] = [], withdrawn: Bool = false, published: Date) {
        self.id = id
        self.version = version
        self.kind = kind
        self.author = author
        self.name = name
        self.summary = summary
        self.games = games
        self.builds = builds
        self.dependencies = dependencies
        self.files = files
        self.buildingAllowed = buildingAllowed
        self.settings = settings
        self.withdrawn = withdrawn
        self.published = published
    }

    public func fits(_ title: TitleID, build: GameBuildID) -> Bool {
        games.contains(title) && (builds.isEmpty || builds.contains(build))
    }
}
