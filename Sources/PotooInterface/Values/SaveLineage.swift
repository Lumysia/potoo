import Foundation

/// How a save version came to be.
public enum SaveOrigin: String, Codable, Hashable, Sendable {
    case played
    case restored
    case imported
    case converted
    /// The player chose this version over others; its parents are every version chosen between.
    case chosen
}

/// One node of a save's history. Every commit, restore, import and choice adds one. The history
/// travels with the save in the game's cloud folder (one append-only file per device, so each
/// file has one writer), which works before a device has a Burrow identity.
public struct SaveLineageEntry: Codable, Hashable, Sendable {
    public var id: String
    public var title: TitleID
    public var slot: UserSlot
    public var digest: Digest
    /// The versions this one was made from: the save a session started on, or for a choice,
    /// every version chosen between.
    public var parents: [Digest]
    public var device: DeviceID
    public var gameBuild: GameBuildID?
    public var at: Date
    public var origin: SaveOrigin
    /// The session that wrote it ran without cheats and code or gameplay mods.
    public var clean: Bool

    public init(id: String = UUID().uuidString, title: TitleID, slot: UserSlot, digest: Digest, parents: [Digest], device: DeviceID, gameBuild: GameBuildID?, at: Date, origin: SaveOrigin, clean: Bool) {
        self.id = id
        self.title = title
        self.slot = slot
        self.digest = digest
        self.parents = parents
        self.device = device
        self.gameBuild = gameBuild
        self.at = at
        self.origin = origin
        self.clean = clean
    }
}

/// A slot's merged save history from every device, and what it says about a pair of copies.
public struct SaveLineage: Hashable, Sendable {
    public var entries: [SaveLineageEntry]

    public init(_ entries: [SaveLineageEntry]) {
        self.entries = entries
    }

    public func knows(_ digest: Digest) -> Bool {
        entries.contains { $0.digest == digest }
    }

    /// The versions nothing was made from: one head means one line of play; more mean the
    /// save forked and only the player can choose.
    public var heads: [Digest] {
        let parents = Set(entries.flatMap(\.parents))
        return Array(Set(entries.map(\.digest)).subtracting(parents)).sorted()
    }

    /// Whether `digest` is `head` or something `head` was made from.
    public func isOnPath(_ digest: Digest, to head: Digest) -> Bool {
        var seen: Set<Digest> = []
        var queue = [head]
        while let next = queue.popLast() {
            if next == digest { return true }
            guard seen.insert(next).inserted else { continue }
            queue += entries.filter { $0.digest == next }.flatMap(\.parents)
        }
        return false
    }

    /// Clean when no version on the way back from `digest` was imported or written unclean.
    public func isClean(_ digest: Digest) -> Bool {
        var seen: Set<Digest> = []
        var queue = [digest]
        while let next = queue.popLast() {
            guard seen.insert(next).inserted else { continue }
            for entry in entries where entry.digest == next {
                if entry.origin == .imported || (entry.origin != .chosen && !entry.clean) { return false }
                queue += entry.parents
            }
        }
        return true
    }
}
