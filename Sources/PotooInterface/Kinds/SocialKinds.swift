import Foundation

/// What lets a person into a friend room: the room, Burrow's ticket bytes, and what the
/// person's build must match. It comes from an invite message, from a friend's room status
/// (with the ticket Burrow adds to their presence for an all-friends room), or from a room link.
public struct RoomPass: Codable, Hashable, Sendable {
    public var room: RoomRef
    public var ticket: Data
    public var title: TitleID
    public var gameName: String
    public var compatibility: RoomCompatibility

    public init(room: RoomRef, ticket: Data, title: TitleID, gameName: String, compatibility: RoomCompatibility) {
        self.room = room
        self.ticket = ticket
        self.title = title
        self.gameName = gameName
        self.compatibility = compatibility
    }

    /// The pass for a friend's room seen in their room status, with the ticket Burrow carries in
    /// their presence.
    public init(status: RoomStatus, ticket: Data) {
        self.init(room: status.room, ticket: ticket, title: status.title, gameName: status.gameName, compatibility: status.compatibility)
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
    public static let descriptor = DataKindDescriptor(name: "potoo.room-invite", version: 1, category: .message(.person), retention: .days(30))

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
    /// The game's own version (its main module's build id), the same on every platform. Two
    /// games that play together never share one; `sharedPlay` is what matches them.
    public var gameBuild: GameBuildID
    /// A digest over the mods that change gameplay; nil when there are none.
    public var gameplayMods: Digest?
    /// The room wire version the engine speaks; nil when the engine doesn't state one.
    public var roomProtocol: Int?
    /// Which games this one plays with; nil when its data doesn't say, and then only its own
    /// build fits.
    public var sharedPlay: SharedPlay?

    public init(gameBuild: GameBuildID, gameplayMods: Digest? = nil, roomProtocol: Int? = nil, sharedPlay: SharedPlay? = nil) {
        self.gameBuild = gameBuild
        self.gameplayMods = gameplayMods
        self.roomProtocol = roomProtocol
        self.sharedPlay = sharedPlay
    }

    /// Whether `other` is this game or one it plays with, whatever their versions.
    public func meets(_ other: RoomCompatibility) -> Bool {
        gameBuild == other.gameBuild || sharedIDs(with: other)
    }

    private func sharedIDs(with other: RoomCompatibility) -> Bool {
        guard let sharedPlay, let theirs = other.sharedPlay else { return false }
        return !Set(sharedPlay.ids).isDisjoint(with: theirs.ids)
    }

    private func isSameVersion(as other: RoomCompatibility) -> Bool {
        gameBuild == other.gameBuild || sharedIDs(with: other) && sharedPlay?.version == other.sharedPlay?.version
    }

    /// The part that keeps two players apart, named for a refusal's details; nil when they fit.
    public func difference(from other: RoomCompatibility) -> Part? {
        if !isSameVersion(as: other) { return .gameVersion }
        if gameplayMods != other.gameplayMods { return .gameplayMods }
        if roomProtocol != other.roomProtocol { return .roomProtocol }
        return nil
    }

    public enum Part: String, Sendable {
        case gameVersion = "game-version"
        case gameplayMods = "gameplay-mods"
        case roomProtocol = "room-protocol"
    }

    /// The refusal for joining a room made with `other` from this side.
    public func mismatch(with other: RoomCompatibility) -> Reason? {
        difference(from: other).map { Reason.buildMismatch.with(["part": $0.rawValue, "needed": other.gameBuild.rawValue]) }
    }
}

/// How a game finds others to play with, as its own data declares it. Two different games that
/// share an id play together, such as the two halves of a pair sold separately.
public struct SharedPlay: Codable, Hashable, Sendable {
    /// Each id once, sorted.
    public let ids: [String]
    /// What paired games that fit together say alike, such as the version they show players; their
    /// build ids differ.
    public let version: String

    public init?(ids: some Sequence<String>, version: String?) {
        let ids = Set(ids).sorted()
        guard !ids.isEmpty, let version, !version.isEmpty else { return nil }
        self.ids = ids
        self.version = version
    }
}

/// Status a device publishes while a session plays: what is played, since when. The room it
/// plays in has its own status (`RoomStatus`).
public struct PlayingStatus: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.playing", version: 1, category: .status(.ownAndFriends, expiry: .seconds(60)))

    public var title: TitleID
    public var gameName: String
    public var since: Date

    public init(title: TitleID, gameName: String, since: Date) {
        self.title = title
        self.gameName = gameName
        self.since = since
    }
}

/// An all-friends room a device hosts, as friends' Play panels list it: published as soon as the
/// room opens, updated as seats fill and the game starts or stops, withdrawn when it closes, and
/// gone by itself when the host's app stops refreshing it. The ticket is not here: Burrow adds it
/// to the host's presence for an all-friends room and leaves it out while the person hides from
/// friends, so a friend sees the room only when both have arrived.
public struct RoomStatus: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.room", version: 1, category: .status(.ownAndFriends, expiry: .seconds(60)))

    public enum Phase: String, Codable, Hashable, Sendable {
        /// Open, and the host's game hasn't started yet.
        case waiting
        /// The host's game runs in the room.
        case playing
    }

    public var room: RoomRef
    public var title: TitleID
    public var gameName: String
    public var compatibility: RoomCompatibility
    public var phase: Phase
    public var players: Int
    public var capacity: Int
    /// When the room opened.
    public var since: Date

    public init(room: RoomRef, title: TitleID, gameName: String, compatibility: RoomCompatibility, phase: Phase, players: Int, capacity: Int, since: Date) {
        self.room = room
        self.title = title
        self.gameName = gameName
        self.compatibility = compatibility
        self.phase = phase
        self.players = players
        self.capacity = capacity
        self.since = since
    }
}

/// The friend room a device hosts and its ticket, for the person's own other devices only: they
/// list and join it whoever else may, so an invite-only room is here and not in `RoomStatus`.
/// Burrow doesn't show a person's own devices' presence, where friends find the ticket.
public struct RoomTicketStatus: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.room-ticket", version: 1, category: .status(.own, expiry: .seconds(60)))

    public var room: RoomRef
    public var ticket: Data
    /// Nil from an app that only shared all-friends rooms, whose `RoomStatus` says the rest.
    public var status: RoomStatus?

    public init(room: RoomRef, ticket: Data, status: RoomStatus?) {
        self.room = room
        self.ticket = ticket
        self.status = status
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

    /// The topics listings are found under: one per id the game shares with others, at its
    /// version, or one for its build when it names none, so a list shows only rooms a player's
    /// build can join.
    public static func topics(title: TitleID, compatibility: RoomCompatibility) -> [String] {
        guard let shared = compatibility.sharedPlay else { return ["potoo/\(title.rawValue)/\(compatibility.gameBuild.rawValue)"] }
        return shared.ids.map { "potoo/\($0)/\(shared.version)" }
    }

    public func encoded() throws(Reason) -> Data {
        let data = try Wire.encode(self)
        guard data.count <= Self.maximumBytes else { throw Reason.tooLarge.with(["bytes": String(data.count)]) }
        return data
    }
}

/// One part of a workshop entry: what kind of content it is and the files it brings.
public struct WorkshopPart: Codable, Hashable, Sendable {
    public var kind: WorkshopKindID
    /// The part's content as digests, in the order they apply.
    public var files: [Digest]

    public init(kind: WorkshopKindID, files: [Digest] = []) {
        self.kind = kind
        self.files = files
    }
}

/// Message sharing a mod with the people of a conversation: what it is, with its files as one
/// archive attached. A later message with the same entry replaces the earlier one.
public struct WorkshopEntry: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.workshop-entry", version: 1, category: .message(.person), maximumBytes: DataKindDescriptor.largestBytes)

    public var id: WorkshopEntryID
    public var version: Int
    /// What the entry brings. A mod that changes both the game's files and its code has a part
    /// for each, and is used or left out as a whole.
    public var parts: [WorkshopPart]
    /// Who shared it; nil for one the player added on this device.
    public var author: PersonRef?
    public var name: LocalizedText
    public var summary: LocalizedText
    public var games: [TitleID]
    /// The game builds it fits; empty fits every build.
    public var builds: [GameBuildID]
    public var published: Date

    public init(id: WorkshopEntryID = .random(), version: Int = 1, parts: [WorkshopPart], author: PersonRef? = nil, name: LocalizedText, summary: LocalizedText = "", games: [TitleID], builds: [GameBuildID] = [], published: Date) {
        self.id = id
        self.version = version
        self.parts = parts
        self.author = author
        self.name = name
        self.summary = summary
        self.games = games
        self.builds = builds
        self.published = published
    }

    /// Whether the entry is for this game at this build. A build the entry names fits when one
    /// id starts with the other: files name a build by as many digits as their format keeps.
    public func fits(_ title: TitleID, build: GameBuildID) -> Bool {
        games.contains(title) && (builds.isEmpty || builds.contains { $0.names(build) })
    }

    /// One selection for each part, in order.
    public var selections: [ModSelection] {
        parts.map { ModSelection(entry: id, version: version, kind: $0.kind, files: $0.files) }
    }
}

extension Identifier where Tag == GameBuildTag {
    func names(_ other: GameBuildID) -> Bool {
        let mine = rawValue, theirs = other.rawValue
        return !mine.isEmpty && !theirs.isEmpty && (mine.hasPrefix(theirs) || theirs.hasPrefix(mine))
    }
}

/// Whom a post is meant for, beyond the friends it was sent to. Only its author's devices read it,
/// so that none of them gives the post to a friend who was left out.
public struct PostReach: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.post-reach", version: 1, category: .message(.app), maximumBytes: 4 * 1024, retention: .days(30))

    /// Friends added later get the post too.
    public var isForEveryone: Bool
    public var except: [PersonRef]

    public init(isForEveryone: Bool, except: [PersonRef] = []) {
        self.isForEveryone = isForEveryone
        self.except = except
    }
}

public struct MomentGame: DataKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.moment-game", version: 1, category: .message(.person), maximumBytes: 4 * 1024)

    public var title: TitleID
    public var gameName: String
    public var players: [PersonRef]
    public var played: Duration
    public var ended: Date

    public init(title: TitleID, gameName: String, players: [PersonRef] = [], played: Duration = .zero, ended: Date) {
        self.title = title
        self.gameName = gameName
        self.players = players
        self.played = played
        self.ended = ended
    }
}
