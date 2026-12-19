import Foundation

/// Where this device keeps installed games, as Settings shows it.
public struct GamesLocation: Hashable, Sendable {
    /// The games folder.
    public var folder: URL
    /// Whether it is the folder in the app's own data, where games are kept until the person chooses another.
    public var isDefault: Bool
    public var presence: FolderPresence
    /// The name of the drive it is on, as the system mounts it, or empty for the start-up disk.
    public var volumeName: String
    /// The free space on its drive, nil while the drive isn't connected.
    public var availableBytes: Int64?

    public init(folder: URL, isDefault: Bool, presence: FolderPresence, volumeName: String, availableBytes: Int64?) {
        self.folder = folder
        self.isDefault = isDefault
        self.presence = presence
        self.volumeName = volumeName
        self.availableBytes = availableBytes
    }
}

/// What moving the games to a chosen folder would do, for the question asked before it.
public struct GamesMove: Hashable, Sendable {
    /// The folder the person chose, nil for the default.
    public var chosen: URL?
    /// The games folder the move makes.
    public var folder: URL
    /// The name of the drive it is on, or empty for the start-up disk.
    public var volumeName: String
    /// What the games take, each stored file counted once.
    public var bytes: Int64
    /// Whether the files are copied to another drive; on the same drive the folder is only renamed.
    public var copies: Bool

    public init(chosen: URL?, folder: URL, volumeName: String, bytes: Int64, copies: Bool) {
        self.chosen = chosen
        self.folder = folder
        self.volumeName = volumeName
        self.bytes = bytes
        self.copies = copies
    }
}

/// The games folder and moving it. A move runs only while no player's part is open, since an
/// open part reads and writes the folder.
public protocol GamesStorage: Sendable {
    func location() async -> GamesLocation
    /// What moving the games to `folder` (nil: the default) would do, nil when they are there
    /// already, or why it can't happen. Changes nothing.
    func plan(to folder: URL?) async throws(Reason) -> GamesMove?
    /// Moves the games, reporting the bytes copied so far. When it fails or is cancelled, the games
    /// stay where they were.
    func move(to folder: URL?, progress: @escaping @Sendable (Int64) -> Void) async throws(Reason)
    /// Says when a drive was connected or ejected, so the location's state is read again.
    func changes() -> AsyncStream<Void>
}
