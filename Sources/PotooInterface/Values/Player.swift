import Foundation

public enum PlayerTag {}

/// One of the players on this device; stable for as long as the player exists here.
public typealias PlayerID = Identifier<PlayerTag>

/// Someone who plays on this device, like a user on a game console: their own saves, library,
/// settings and play history, and optionally their own online identity.
public struct Player: Codable, Hashable, Identifiable, Sendable {
    /// The most players one device holds, as many as a console's users.
    public static let limit = 8

    public var id: PlayerID
    public var name: String
    public var avatar: PlayerAvatar
    /// The online identity this player plays as on this device; nil for a local player. For an
    /// online player, `name` and `avatar` follow the identity's profile.
    public var person: PersonID?
    /// The engine's user slot this player has on this device, kept for as long as they exist
    /// here: their saves are under it. Every player shares the device's saves of a game, as
    /// users of one console do.
    public var slot: UserSlot
    public var added: Date

    public init(id: PlayerID = .random(), name: String, avatar: PlayerAvatar, person: PersonID? = nil, slot: UserSlot = .primary, added: Date = Date()) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.person = person
        self.slot = slot
        self.added = added
    }

    /// The slot a new player gets: the lowest one nobody on this device has.
    public static func freeSlot(among players: [Player]) -> UserSlot? {
        let taken = Set(players.map(\.slot))
        return (1...limit).lazy.compactMap { UserSlot(rawValue: $0) }.first { !taken.contains($0) }
    }

    public var isOnline: Bool { person != nil }

    /// The longest name in UTF-8 bytes, as long as a game's user name may be.
    public static let nameBytes = 32

    /// A name as it is kept: trimmed, and nil when empty or too long for games to show.
    public static func name(_ text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= nameBytes, !name.contains(where: \.isNewline) else { return nil }
        return name
    }
}

/// A player's picture: one registered animal on one registered colour. The names are stable;
/// the interface draws each one and ignores a name it doesn't know.
public struct PlayerAvatar: Codable, Hashable, Sendable {
    public static let animals = ["cat", "dog", "hare", "tortoise", "bird", "fish", "lizard", "ladybug", "ant"]
    public static let colors = ["blue", "orange", "green", "pink", "purple", "teal", "red", "yellow", "indigo", "mint"]

    public var animal: String
    public var color: String

    public init(animal: String, color: String) {
        self.animal = animal
        self.color = color
    }

    /// The picture a new player gets: the first animal and colour pair nobody on this device
    /// has yet.
    public static func next(after taken: [PlayerAvatar]) -> PlayerAvatar {
        let used = Set(taken)
        let pairs = (0..<(animals.count * colors.count)).map { PlayerAvatar(animal: animals[$0 % animals.count], color: colors[$0 % colors.count]) }
        return pairs.first { !used.contains($0) } ?? pairs[0]
    }
}
