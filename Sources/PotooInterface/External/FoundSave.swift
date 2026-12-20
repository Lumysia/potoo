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
    /// The digest the engine's save report gives these bytes once they are a slot's save.
    public var digest: Digest
    /// When the save was last written there.
    public var saved: Date
    public var bytes: Int64
    public var folder: URL

    public init(title: TitleID?, source: Source, player: String?, digest: Digest, saved: Date, bytes: Int64, folder: URL) {
        self.title = title
        self.source = source
        self.player = player
        self.digest = digest
        self.saved = saved
        self.bytes = bytes
        self.folder = folder
    }
}
