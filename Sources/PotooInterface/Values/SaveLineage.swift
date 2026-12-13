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
///
/// Parents are entry ids, not digests: a digest names content, and the same content can come
/// back (a restore, a game writing identical bytes), while an entry is one version in history.
public struct SaveLineageEntry: Codable, Hashable, Sendable {
    public var id: String
    public var title: TitleID
    public var slot: UserSlot
    public var digest: Digest
    /// The entries this version was made from: the version a session started on, or for a
    /// choice, every version chosen between (the chosen one included).
    public var parents: [String]
    public var device: DeviceID
    public var gameBuild: GameBuildID?
    public var at: Date
    public var origin: SaveOrigin
    /// The session that wrote it ran without cheats and code or gameplay mods.
    public var clean: Bool

    public init(id: String = UUID().uuidString, title: TitleID, slot: UserSlot, digest: Digest, parents: [String], device: DeviceID, gameBuild: GameBuildID?, at: Date, origin: SaveOrigin, clean: Bool) {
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
        walk(from: head, throughChoices: .allSides).contains { $0.digest == digest }
    }

    /// Clean when nothing in the version's own history was imported or written unclean. A choice
    /// supersedes what it was chosen over without inheriting it, so only the chosen side counts.
    public func isClean(_ entry: SaveLineageEntry) -> Bool {
        walk(from: entry, throughChoices: .chosenSide).allSatisfy { $0.origin != .imported && ($0.origin == .chosen || $0.clean) }
    }

    private enum ChoiceWalk {
        case allSides
        case chosenSide
    }

    private func walk(from start: SaveLineageEntry, throughChoices: ChoiceWalk) -> [SaveLineageEntry] {
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<String> = []
        var visited: [SaveLineageEntry] = []
        var queue = [start]
        while let next = queue.popLast() {
            guard seen.insert(next.id).inserted else { continue }
            visited.append(next)
            let parents = next.parents.compactMap { byID[$0] }
            queue += next.origin == .chosen && throughChoices == .chosenSide ? parents.filter { $0.digest == next.digest } : parents
        }
        return visited
    }
}
