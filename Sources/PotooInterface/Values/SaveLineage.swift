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

    /// Heads with the same bytes made one line again. Every device that joins them writes the same
    /// entry, so joining never makes new heads.
    static func joining(_ heads: [SaveLineageEntry], device: DeviceRef, peer: String?) -> SaveLineageEntry? {
        let heads = heads.sorted { $0.id < $1.id }
        guard let first = heads.first, let at = heads.map(\.at).max() else { return nil }
        let id = "joined/" + Digest.sha256(of: Data(heads.map(\.id).joined(separator: "\n").utf8)).rawValue
        return SaveLineageEntry(id: id, title: first.title, part: first.part, digest: first.digest, parents: heads.map(\.id), device: device, peer: peer, gameBuild: first.gameBuild, at: at, origin: .chosen, source: first.id)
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

    /// The last version with this content: a head that holds it, or else one no other version with
    /// it follows. Clocks only choose between versions the history itself doesn't order.
    public func version(of digest: Digest) -> SaveLineageEntry? {
        heads.first { $0.digest == digest } ?? last(of: entries.filter { $0.digest == digest })
    }

    private func last(of versions: [SaveLineageEntry]) -> SaveLineageEntry? {
        guard versions.count > 1 else { return versions.first }
        let ids = Set(versions.map(\.id))
        let ends = versions.filter { descendants(of: $0.id).isDisjoint(with: ids.subtracting([$0.id])) }
        return (ends.isEmpty ? versions : ends).max { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    /// The entry whose content `entry` holds: its named source, or for content whose history
    /// arrived after it was taken, the newest entry with those bytes that doesn't follow it and
    /// was itself written rather than taken without a source.
    public func source(of entry: SaveLineageEntry) -> SaveLineageEntry? {
        guard entry.takesContent else { return nil }
        let byID = index()
        if let id = entry.source { return byID[id] }
        let later = descendants(of: entry.id)
        return last(of: entries.filter { candidate in
            candidate.digest == entry.digest && candidate.id != entry.id && !later.contains(candidate.id) && !(candidate.takesContent && candidate.source == nil)
        })
    }

    /// The versions nothing was made from: one head means one line of play; more mean the save
    /// forked and only the player can choose.
    public var heads: [SaveLineageEntry] {
        let linked = Set(entries.flatMap { links(of: $0) })
        return entries.filter { !linked.contains($0.id) }.sorted { $0.id < $1.id }
    }

    /// The heads to go by on a device whose player went on without `leftOpen`: such a line counts
    /// again once its save is one of the copies here.
    public func heads(without leftOpen: Set<String>, here: [Digest?]) -> [SaveLineageEntry] {
        let copies = Set(here), all = heads
        let counted = all.filter { !leftOpen.contains($0.id) || copies.contains($0.digest) }
        return counted.isEmpty ? all : counted
    }

    /// The heads in `leftOpen` whose save still isn't one of the copies here.
    public func waiting(among leftOpen: Set<String>, beside report: SaveReport) -> [SaveLineageEntry] {
        heads.filter { leftOpen.contains($0.id) && $0.digest != report.local?.digest && $0.digest != report.cloud?.digest }
    }

    /// The version a session taking `chosen` goes on from, and the entry to add first when the
    /// player's decision settles versions, several heads hold these bytes, or the history doesn't
    /// know them. `current` is the version this device was on.
    public func start(taking chosen: Digest, by decision: SaveDecision, current: String?, of title: TitleID, part: SavePart, device: DeviceRef, peer: String?) -> (entry: SaveLineageEntry, isNew: Bool) {
        let same = heads.filter { $0.digest == chosen }
        let version = same.first ?? entries.first { $0.id == current && $0.digest == chosen } ?? version(of: chosen)
        if decision.settles.isEmpty {
            if same.count > 1, let joined = SaveLineageEntry.joining(same, device: device, peer: peer) { return (joined, true) }
            if let version { return (version, false) }
        }
        let parents = decision.settles + same.map(\.id).filter { !decision.settles.contains($0) }
        return (SaveLineageEntry(title: title, part: part, digest: chosen, parents: parents, device: device, peer: peer, gameBuild: version?.gameBuild, at: Date(), origin: .chosen, source: version?.id), true)
    }

    /// What a save put in place of `replaced` follows: the version this device was on, and every head
    /// with the bytes it replaces.
    public func parents(replacing replaced: Digest?, current: String?) -> [String] {
        let same = heads.filter { $0.digest == replaced }.map(\.id)
        return (current.map { [$0] } ?? []).filter { !same.contains($0) } + same
    }

    /// Whether content `digest` is `head` or appears in what `head` was made from.
    public func isOnPath(_ digest: Digest, to head: SaveLineageEntry) -> Bool {
        path(to: head).contains { $0.digest == digest }
    }

    /// Whether play went on from content `earlier` to `digest`. When each lies on the other's path,
    /// only their last versions decide, and between lines that crossed both ways neither follows.
    public func follows(_ digest: Digest, _ earlier: Digest) -> Bool {
        guard digest != earlier, let version = version(of: digest), let last = self.version(of: earlier) else { return false }
        let path = path(to: version)
        return path.contains { $0.id == last.id } || path.contains { $0.digest == earlier } && !isOnPath(digest, to: last)
    }

    private func path(to head: SaveLineageEntry) -> [SaveLineageEntry] {
        let byID = index()
        var found: [String: SaveLineageEntry] = [:]
        var queue = [head]
        while let next = queue.popLast() {
            guard found.updateValue(next, forKey: next.id) == nil else { continue }
            queue += links(of: next).compactMap { byID[$0] }
        }
        return Array(found.values)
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
