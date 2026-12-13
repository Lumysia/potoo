import Foundation

/// Message inviting a friend into a room; also the card in chat and the notification's content.
/// The host edits the message as the room fills or closes, so every copy shows the same state.
public struct RoomInvite: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.room-invite", version: 1, category: .message, retention: .days(30))

    public enum State: Codable, Hashable, Sendable {
        case open(players: Int, capacity: Int)
        case full
        case closed
    }

    public var room: RoomID
    /// Burrow's room ticket bytes; holding it lets a person ask the host to enter.
    public var ticket: Data
    public var title: TitleID
    public var gameName: String
    /// What a member's build must match to play together.
    public var compatibility: RoomCompatibility
    public var expires: Date
    public var state: State

    public init(room: RoomID, ticket: Data, title: TitleID, gameName: String, compatibility: RoomCompatibility, expires: Date, state: State) {
        self.room = room
        self.ticket = ticket
        self.title = title
        self.gameName = gameName
        self.compatibility = compatibility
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

/// Status a device publishes while a session plays. What is played, whether the room can be
/// joined, and the ticket are separate: the ticket is there only when the host opened the room to friends.
public struct PlayingStatus: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.playing", version: 1, category: .status(.ownAndFriends, expiry: .seconds(60)))

    public var title: TitleID
    public var gameName: String
    public var since: Date
    public var room: RoomID?
    public var joinable: Bool
    public var ticket: Data?

    public init(title: TitleID, gameName: String, since: Date, room: RoomID? = nil, joinable: Bool = false, ticket: Data? = nil) {
        self.title = title
        self.gameName = gameName
        self.since = since
        self.room = room
        self.joinable = joinable
        self.ticket = ticket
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
