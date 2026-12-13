import Foundation

/// How a save version came to be.
public enum SaveOrigin: String, Codable, Hashable, Sendable {
    case played
    case restored
    case imported
    case converted
    /// The player chose this version over others; its parents are the heads the choice settled.
    case chosen
}

/// One node of a save's history. Every commit, restore, import and choice adds one. The history
/// travels with the save in the game's cloud folder (one append-only file per device, so each
/// file has one writer), which works before a device has a Burrow identity.
///
/// Parents are entry ids, not digests: a digest names content, and the same content can come
/// back (a restore, a game writing identical bytes), while an entry is one version in history.
public struct SaveLineageEntry: Codable, Hashable, Sendable {
    public var id: String
    public var title: TitleID
    public var slot: UserSlot
    public var digest: Digest
    /// The entries this version was made from: the version a session started on, or for a
    /// choice, the heads the player was shown and chose between.
    public var parents: [String]
    /// For a choice, the entry whose content was picked; nil when it has no history here yet
    /// (a cloud copy from a device whose lineage hasn't arrived).
    public var chosen: String?
    public var device: DeviceID
    public var gameBuild: GameBuildID?
    public var at: Date
    public var origin: SaveOrigin
    /// The session that wrote it ran without cheats and code or gameplay mods.
    public var clean: Bool

    public init(id: String = UUID().uuidString, title: TitleID, slot: UserSlot, digest: Digest, parents: [String], device: DeviceID, gameBuild: GameBuildID?, at: Date, origin: SaveOrigin, clean: Bool, chosen: String? = nil) {
        self.id = id
        self.chosen = chosen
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

    /// The newest version with this content.
    public func version(of digest: Digest) -> SaveLineageEntry? {
        entries.filter { $0.digest == digest }.max { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    /// The versions nothing was made from: one head means one line of play; more mean the save
    /// forked and only the player can choose.
    public var heads: [SaveLineageEntry] {
        let parents = Set(entries.flatMap(\.parents))
        return entries.filter { !parents.contains($0.id) }.sorted { $0.id < $1.id }
    }

    /// Whether content `digest` is `head` or appears in what `head` was made from.
    public func isOnPath(_ digest: Digest, to head: SaveLineageEntry) -> Bool {
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<String> = []
        var queue = [head]
        while let next = queue.popLast() {
            guard seen.insert(next.id).inserted else { continue }
            if next.digest == digest { return true }
            queue += (next.parents + (next.chosen.map { [$0] } ?? [])).compactMap { byID[$0] }
        }
        return false
    }

    /// The heads that hold different content: more than one means the save forked and only the
    /// player can choose. Heads with the same bytes are one line.
    public var forked: Bool {
        Set(heads.map(\.digest)).count > 1
    }

    /// Clean when the version's whole history is here and nothing in it was imported or written
    /// unclean. A choice supersedes what it was chosen over without inheriting it, so only the
    /// chosen entry counts. A parent that hasn't arrived, or a choice without its chosen entry,
    /// makes the version unclean until it does.
    public func isClean(_ entry: SaveLineageEntry) -> Bool {
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<String> = []
        var queue = [entry]
        while let next = queue.popLast() {
            guard seen.insert(next.id).inserted else { continue }
            guard next.origin != .imported else { return false }
            let parents: [String]
            if next.origin == .chosen {
                guard let chosen = next.chosen else { return false }
                parents = [chosen]
            } else {
                guard next.clean else { return false }
                parents = next.parents
            }
            for id in parents {
                guard let parent = byID[id] else { return false }
                queue.append(parent)
            }
        }
        return true
    }
}
