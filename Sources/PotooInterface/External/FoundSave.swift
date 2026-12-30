import Foundation

/// A game save found in files brought from elsewhere (another emulator, an older app, a save
/// manager's backup), staged in `folder` with the layout `EngineRuntime.restoreSave` takes.
public struct FoundSave: Hashable, Sendable {
    /// What wrote the files the save came from.
    public enum Source: String, Hashable, Sendable {
        /// An app on the same engine, with its own save folders.
        case nxnative
        case ryujinx
        /// Bare save files, as save managers back them up.
        case files
    }

    /// The game, when the files name it; nil when the player has to say.
    public var title: TitleID?
    public var source: Source
    /// Who played it there, as the files name them (a profile name, a user number or id); nil
    /// when they don't.
    public var player: String?
    /// A player's save or a device's, as far as the files tell: a game that keeps only one kind
    /// takes it as that one.
    public var kind: SaveKind
    /// The upper half of the console user id the save was made under (16 hex digits), when the
    /// files name it: a save tied to its resident opens only under the same one.
    public var consoleUser: String?
    /// The digest the engine's save report gives these bytes once they are a save here.
    public var digest: Digest
    /// When the save was last written there.
    public var saved: Date
    public var bytes: Int64
    public var folder: URL

    /// Bare files of a game nobody named: which engine reads them isn't known either.
    public var isUnplaced: Bool { title == nil && source == .files }

    public init(title: TitleID?, source: Source, player: String?, kind: SaveKind = .player, consoleUser: String? = nil, digest: Digest, saved: Date, bytes: Int64, folder: URL) {
        self.title = title
        self.source = source
        self.kind = kind
        self.consoleUser = consoleUser
        self.player = player
        self.digest = digest
        self.saved = saved
        self.bytes = bytes
        self.folder = folder
    }
}

/// Copies of one game's saves on their way out of this device, with what a save has to keep to be
/// read as the same one elsewhere.
public struct SaveCopies: Hashable, Sendable {
    public var title: TitleID
    public var folders: [SaveKind: URL]
    /// The name of the player whose save it is.
    public var player: String
    /// The console user id the player chose for the game (`SavePolicy.consoleUser`).
    public var consoleUser: String?
    /// The person the console user id is made from when none was chosen; nil when it is this
    /// device's own.
    public var person: PersonRef?

    public init(title: TitleID, folders: [SaveKind: URL], player: String, consoleUser: String? = nil, person: PersonRef? = nil) {
        self.title = title
        self.folders = folders
        self.player = player
        self.consoleUser = consoleUser
        self.person = person
    }
}
