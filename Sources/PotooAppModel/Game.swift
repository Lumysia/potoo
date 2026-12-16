import Foundation
import PotooInterface

public struct Game: Identifiable, Hashable, Sendable {
    public var id: TitleID
    public var name: String
    public var lastPlayed: Date?
    public var install: InstallState
    /// The cover image's file on this device; nil while it is fetched or when the host has none.
    public var cover: URL?
    /// The game's wide key art on this device, when its host offers one.
    public var banner: URL?

    public init(item: LibraryItem, install: InstallState?, records: [PlayRecord], cover: URL?, banner: URL? = nil) {
        id = item.entry.title
        name = item.entry.name
        lastPlayed = records.map(\.ended).max()
        self.install = install ?? InstallState(title: item.entry.title)
        self.cover = cover
        self.banner = banner
    }

    public var isInstalled: Bool { install.current != nil }

    /// Whether the game's host now makes a newer build than the one installed.
    public var hasUpdate: Bool { install.updateAvailable }
}
