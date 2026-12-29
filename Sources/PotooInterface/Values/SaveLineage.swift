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
    /// its session, part and commit number.
    public var id: String
    public var title: TitleID
    public var part: SavePart
    public var digest: Digest
    /// What this version follows in time: the version a session started on, the heads a choice
    /// settled, or the version a restore replaced.
    public var parents: [String]
    /// For a choice or a restore, the entry whose content it holds. Nil when that content's
    /// history hasn't arrived here; the lineage then finds it by digest once it does.
    public var source: String?
    public var device: DeviceRef
    /// The device's id in Burrow when it had an identity, so another device can name it as the
    /// person knows it.
    public var peer: String?
    public var gameBuild: GameBuildID?
    public var at: Date
    public var origin: SaveOrigin

    public init(id: String = UUID().uuidString, title: TitleID, part: SavePart, digest: Digest, parents: [String], device: DeviceRef, peer: String? = nil, gameBuild: GameBuildID?, at: Date, origin: SaveOrigin, source: String? = nil) {
        self.id = id
        self.source = source
        self.title = title
        self.part = part
        self.digest = digest
        self.parents = parents
        self.device = device
        self.peer = peer
        self.gameBuild = gameBuild
        self.at = at
        self.origin = origin
    }

    /// The commit entry's id, the same on every replay of the session's evidence.
    public static func commitID(session: SessionID, part: SavePart, number: Int) -> String {
        "\(session.rawValue)/\(part.rawValue)/\(number)"
    }

    /// The entry of a session's commit, the same whoever writes it.
    public static func played(_ commit: SaveCommit, as part: SavePart, after parent: String?, of title: TitleID, session: SessionID, gameBuild: GameBuildID, device: DeviceRef, peer: String?) -> SaveLineageEntry {
        SaveLineageEntry(id: commitID(session: session, part: commit.part, number: commit.number), title: title, part: part, digest: commit.digest, parents: parent.map { [$0] } ?? [], device: device, peer: peer, gameBuild: gameBuild, at: commit.at, origin: .played)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, digest, parents, source, device, peer, gameBuild, at, origin
        case part = "slot"
    }

    /// Holds content taken from another entry rather than written by a session.
    public var takesContent: Bool {
        origin == .chosen || origin == .restored
    }
}

/// One save's merged history from every device, and what it says about a pair of copies.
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

    /// The heads to go by on a device whose player went on without `leftOpen`: such a line counts
    /// again once its save is one of the copies here.
    public func heads(without leftOpen: Set<String>, here: [SaveVersion?]) -> [SaveLineageEntry] {
        let copies = Set(here.compactMap { $0?.digest }), all = heads
        let counted = all.filter { !leftOpen.contains($0.id) || copies.contains($0.digest) }
        return counted.isEmpty ? all : counted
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

    /// Whether content `digest` is `earlier` or was made from it, by the newest version that holds it.
    public func descends(_ digest: Digest, from earlier: Digest) -> Bool {
        digest == earlier || version(of: digest).map { isOnPath(earlier, to: $0) } ?? false
    }

    /// The heads that hold different content: more than one means the save forked and only the
    /// player can choose. Heads with the same bytes are one line.
    public var forked: Bool {
        heads.areApart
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

extension [SaveLineageEntry] {
    /// Whether these heads hold different content.
    public var areApart: Bool { Set(map(\.digest)).count > 1 }
}
