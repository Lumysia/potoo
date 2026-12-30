import Foundation

/// A game file the player picked, with the digest of its bytes.
public struct PickedFile: Hashable, Sendable {
    public var url: URL
    public var digest: Digest

    public init(url: URL, digest: Digest) {
        self.url = url
        self.digest = digest
    }
}

/// One piece of a game prepared on this device and where it goes in the installed game's folder.
public struct PreparedPart: Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case file(URL)
        /// Taken over as it is from the game the new files join.
        case installed(Chunk)
    }

    public var role: ChunkRole
    public var source: Source
    public var path: String
    public var isArchive: Bool

    public init(role: ChunkRole = .gameData, source: Source, path: String, isArchive: Bool = false) {
        self.role = role
        self.source = source
        self.path = path
        self.isArchive = isArchive
    }
}

/// A game an engine prepared from picked files. When they join an installed game, everything here
/// is told as it is with both together, except where nil or empty means "as before".
public struct PreparedGame: Hashable, Sendable {
    public var title: TitleID
    /// Empty for the name it already has.
    public var name: LocalizedText
    public var gameBuild: GameBuildID
    /// Nil for the base game that is already installed.
    public var base: Digest?
    public var update: Digest?
    public var version: Int64
    /// The version the game shows players.
    public var displayVersion: String?
    public var addOns: [HostGame.Content]
    /// Its square art by BCP-47 language tag; empty for the art it already has.
    public var covers: [String: URL]
    /// Its wide key art; nil for the one it already has.
    public var banner: URL?
    public var parts: [PreparedPart]

    public init(title: TitleID, name: LocalizedText = LocalizedText([:]), gameBuild: GameBuildID, base: Digest?, update: Digest? = nil, version: Int64, displayVersion: String? = nil, addOns: [HostGame.Content] = [], covers: [String: URL] = [:], banner: URL? = nil, parts: [PreparedPart]) {
        self.title = title
        self.name = name
        self.gameBuild = gameBuild
        self.base = base
        self.update = update
        self.version = version
        self.displayVersion = displayVersion
        self.addOns = addOns
        self.covers = covers
        self.banner = banner
        self.parts = parts
    }
}

/// How an engine takes games from files the player has, on this device alone.
public protocol GamePreparer: Sendable {
    /// The engine as this copy of the app carries it. A new version of it asks for no new game
    /// files, so its commit changes only when the parts it makes of them do.
    var offer: EngineOffer { get }

    /// Endings of the files it can read, in lower case and without the dot.
    var fileEndings: Set<String> { get }

    /// The game a file belongs to, as itself, an update or an add-on; nil for one this engine
    /// doesn't play.
    func title(of file: URL) async throws(Reason) -> TitleID?

    /// Makes one game of `files`, which all belong to it, and of what is `installed` of it from
    /// earlier files. New files it makes go into `folder`, which is empty and deleted afterwards.
    /// Throws `gameFileNeedsGame`, naming the `file`, for an update or add-on with no game to join.
    func prepare(_ files: [PickedFile], onto installed: InstalledBuild?, in folder: URL) async throws(Reason) -> PreparedGame

    /// `ArtifactManifest.engineData` for the parts once their chunks are known.
    func engineData(for parts: [(part: PreparedPart, chunk: Chunk)]) throws(Reason) -> Data
}

/// Takes games from files the player picked on this device.
public protocol GameFiles: Sendable {
    /// Endings of the files it can read, in lower case and without the dot.
    var fileEndings: Set<String> { get }

    /// Takes one game's files, or an update and add-ons for a game added this way before. It is
    /// then the only game in the catalog of the source returned, and installs from there. Throws
    /// `gameFileUnknown`, `gameFilesApart` or `gameFileNeedsGame`, each naming the `file`.
    func add(_ files: [URL]) async throws(Reason) -> PersonRef
}

extension PersonRef {
    private static let pickedFiles = "picked-files:"

    /// The source of a game made of files picked on a device, which `id` tells from the others.
    public static func pickedFiles(_ id: String) -> PersonRef { PersonRef(pickedFiles + id) }

    public var isPickedFiles: Bool { rawValue.hasPrefix(Self.pickedFiles) }

    public var pickedFilesID: String? { isPickedFiles ? String(rawValue.dropFirst(Self.pickedFiles.count)) : nil }
}
