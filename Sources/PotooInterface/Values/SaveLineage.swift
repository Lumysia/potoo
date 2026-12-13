import Foundation

/// How a save version came to be.
public enum SaveOrigin: String, Codable, Hashable, Sendable {
    case played
    case restored
    case imported
    case converted
    /// A session took this content: the player chose it over others (its parents are the heads
    /// the choice settled), or its history hadn't arrived here yet.
    case chosen
}

/// One node of a save's history. Every commit, restore, import and choice adds one. The history
/// travels with the save in the game's cloud folder (one append-only file per device, so each
/// file has one writer), which works before a device has a Burrow identity.
///
/// Parents are entry ids, not digests: a digest names content, and the same content can come
/// back (a restore, a game writing identical bytes), while an entry is one version in history.
public struct SaveLineageEntry: Codable, Hashable, Sendable {
    /// Stable for what it records, so writing the same fact twice adds nothing: a commit's id is
    /// its session, slot and commit number.
    public var id: String
    public var title: TitleID
    public var slot: UserSlot
    public var digest: Digest
    /// What this version follows in time: the version a session started on, the heads a choice
    /// settled, or the version a restore replaced.
    public var parents: [String]
    /// For a choice or a restore, the entry whose content it holds, which its clean credit comes
    /// from. Nil when that content's history hasn't arrived here; the lineage then finds it by
    /// digest once it does.
    public var source: String?
    public var device: DeviceID
    public var gameBuild: GameBuildID?
    public var at: Date
    public var origin: SaveOrigin
    /// The session that wrote it ran without cheats and code or gameplay mods.
    public var clean: Bool

    public init(id: String = UUID().uuidString, title: TitleID, slot: UserSlot, digest: Digest, parents: [String], device: DeviceID, gameBuild: GameBuildID?, at: Date, origin: SaveOrigin, clean: Bool, source: String? = nil) {
        self.id = id
        self.source = source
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

    /// The commit entry's id, the same on every replay of the session's evidence.
    public static func commitID(session: SessionID, slot: UserSlot, number: Int) -> String {
        "\(session.rawValue)/\(slot.rawValue)/\(number)"
    }

    /// Holds content taken from another entry rather than written by a session.
    public var takesContent: Bool {
        origin == .chosen || origin == .restored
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

    /// The entry whose content `entry` holds: its named source, or for content whose history
    /// arrived after it was taken, the newest entry with those bytes that doesn't follow it and
    /// was itself written rather than taken without a source.
    public func source(of entry: SaveLineageEntry) -> SaveLineageEntry? {
        guard entry.takesContent else { return nil }
        let byID = index()
        if let id = entry.source { return byID[id] }
        let later = descendants(of: entry.id)
        return entries.filter { candidate in
            candidate.digest == entry.digest && candidate.id != entry.id && !later.contains(candidate.id) && !(candidate.takesContent && candidate.source == nil)
        }.max { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    /// The versions nothing was made from: one head means one line of play; more mean the save
    /// forked and only the player can choose.
    public var heads: [SaveLineageEntry] {
        let linked = Set(entries.flatMap { links(of: $0) })
        return entries.filter { !linked.contains($0.id) }.sorted { $0.id < $1.id }
    }

    /// Whether content `digest` is `head` or appears in what `head` was made from.
    public func isOnPath(_ digest: Digest, to head: SaveLineageEntry) -> Bool {
        let byID = index()
        var seen: Set<String> = []
        var queue = [head]
        while let next = queue.popLast() {
            guard seen.insert(next.id).inserted else { continue }
            if next.digest == digest { return true }
            queue += links(of: next).compactMap { byID[$0] }
        }
        return false
    }

    /// The heads that hold different content: more than one means the save forked and only the
    /// player can choose. Heads with the same bytes are one line.
    public var forked: Bool {
        Set(heads.map(\.digest)).count > 1
    }

    /// Clean when the version's whole history is here and nothing in it was imported or written
    /// unclean. A choice or a restore takes its credit from its source alone, not from what it
    /// replaced. A parent or source that hasn't arrived makes the version unclean until it does.
    public func isClean(_ entry: SaveLineageEntry) -> Bool {
        let byID = index()
        var seen: Set<String> = []
        var queue = [entry]
        while let next = queue.popLast() {
            guard seen.insert(next.id).inserted else { continue }
            guard next.origin != .imported else { return false }
            if next.takesContent {
                guard let source = source(of: next) else { return false }
                queue.append(source)
                continue
            }
            guard next.clean else { return false }
            for id in next.parents {
                guard let parent = byID[id] else { return false }
                queue.append(parent)
            }
        }
        return true
    }

    private func links(of entry: SaveLineageEntry) -> [String] {
        entry.parents + (source(of: entry).map { [$0.id] } ?? [])
    }

    private func index() -> [String: SaveLineageEntry] {
        Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func descendants(of id: String) -> Set<String> {
        var children: [String: [String]] = [:]
        for entry in entries {
            for parent in entry.parents + (entry.source.map { [$0] } ?? []) { children[parent, default: []].append(entry.id) }
        }
        var found: Set<String> = []
        var queue = [id]
        while let next = queue.popLast() {
            for child in children[next] ?? [] where found.insert(child).inserted { queue.append(child) }
        }
        return found
    }
}
