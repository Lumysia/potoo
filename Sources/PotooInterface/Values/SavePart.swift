import Foundation

/// Whose a save is, the same on every device.
public enum SaveOwner: Codable, Hashable, Sendable {
    case person(PersonRef)
    /// The console itself: every player on the device shares it, and in the cloud it is the first
    /// player's, so two people who use one cloud never meet each other's.
    case device(of: PersonRef)
}

/// The kinds of save a game can keep.
public enum SaveKind: String, CaseIterable, Codable, Hashable, Sendable {
    /// One per player.
    case player
    /// One per device, shared by its players, as an Animal Crossing island is.
    case device
}

/// One of a game's saves on this device: a player's own, or the one the device's players share.
/// Written as a number: the player's slot, or 0 for the device's.
public enum SavePart: Hashable, Comparable, Sendable {
    case player(UserSlot)
    case device

    public init?(rawValue: Int) {
        if rawValue == 0 {
            self = .device
        } else if let slot = UserSlot(rawValue: rawValue) {
            self = .player(slot)
        } else {
            return nil
        }
    }

    public init(_ kind: SaveKind, of slot: UserSlot) {
        self = kind == .device ? .device : .player(slot)
    }

    public var rawValue: Int {
        switch self {
        case .player(let slot): slot.rawValue
        case .device: 0
        }
    }

    public var kind: SaveKind {
        switch self {
        case .player: .player
        case .device: .device
        }
    }

    public static func < (lhs: SavePart, rhs: SavePart) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

extension SavePart: Codable {
    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(Int.self)
        guard let part = SavePart(rawValue: value) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "save part \(value)"))
        }
        self = part
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Where a game's saves are kept in the cloud, each on its own: two people on one device may keep
/// theirs in different places. A person's save is kept under who they are, so it finds them in any
/// slot of any device; the device's own is in a folder of the person it belongs to. A save missing
/// here stays on this device.
public struct SaveCloudPlace: Codable, Hashable, Sendable {
    public struct Save: Codable, Hashable, Sendable {
        public var owner: SaveOwner
        /// What the engine syncs the save with.
        public var folder: URL
        /// The game's folder, which holds the save's history.
        public var game: URL

        public init(owner: SaveOwner, folder: URL, game: URL) {
            self.owner = owner
            self.folder = folder
            self.game = game
        }
    }

    public struct Device: Hashable, Sendable {
        public var owner: PersonRef
        public var folder: URL

        public init(owner: PersonRef, folder: URL) {
            self.owner = owner
            self.folder = folder
        }
    }

    public var saves: [SavePart: Save]

    public init(saves: [SavePart: Save]) {
        self.saves = saves
    }

    /// Every save in one game folder.
    public init(folder: URL, people: [UserSlot: PersonRef], device: Device?) {
        saves = Dictionary(uniqueKeysWithValues: people.map { slot, person in (.player(slot), Save(owner: .person(person), folder: folder, game: folder)) })
        saves[.device] = device.map { Save(owner: .device(of: $0.owner), folder: $0.folder, game: folder) }
    }

    public var people: [UserSlot: PersonRef] {
        saves.reduce(into: [:]) { people, save in
            if case .player(let slot) = save.key, case .person(let person) = save.value.owner { people[slot] = person }
        }
    }

    public func owner(of part: SavePart) -> SaveOwner? { saves[part]?.owner }
    public func folder(of part: SavePart) -> URL? { saves[part]?.folder }
}

/// A copy from before players had saves of their own, when one copy held the first player's save
/// and the device's together: the digest it had whole, and the saves it holds now that each is
/// one of its own.
public struct JointSave: Hashable, Sendable {
    public var digest: Digest
    public var parts: [SaveKind: SaveVersion]

    public init(digest: Digest, parts: [SaveKind: SaveVersion]) {
        self.digest = digest
        self.parts = parts
    }
}
