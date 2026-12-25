import Foundation

/// Whose a save is, the same on every device.
public enum SaveOwner: Hashable, Sendable {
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

/// Where a game's saves are kept in the cloud: the game's folder, and who plays in each slot of
/// this device. A person's save is kept under who they are, so it finds them in any slot of any
/// device; the device's own is in a folder of the person it belongs to. A slot without a person
/// stays on this device, and so does the device's save when nobody owns it.
public struct SaveCloudPlace: Hashable, Sendable {
    public struct Device: Hashable, Sendable {
        public var owner: PersonRef
        public var folder: URL

        public init(owner: PersonRef, folder: URL) {
            self.owner = owner
            self.folder = folder
        }
    }

    public var folder: URL
    public var people: [UserSlot: PersonRef]
    public var device: Device?

    public init(folder: URL, people: [UserSlot: PersonRef], device: Device?) {
        self.folder = folder
        self.people = people
        self.device = device
    }

    public func owner(of part: SavePart) -> SaveOwner? {
        switch part {
        case .player(let slot): people[slot].map(SaveOwner.person)
        case .device: device.map { .device(of: $0.owner) }
        }
    }

    public func folder(of part: SavePart) -> URL? {
        switch part {
        case .player: folder
        case .device: device?.folder
        }
    }
}

extension [UserSlot: PersonRef] {
    /// Whose the device's own save is: the first player's.
    public var deviceOwner: PersonRef? { self[.primary] }

    public func owner(of part: SavePart) -> SaveOwner? {
        switch part {
        case .player(let slot): self[slot].map(SaveOwner.person)
        case .device: deviceOwner.map { .device(of: $0) }
        }
    }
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
