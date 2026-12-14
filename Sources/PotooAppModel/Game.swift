import Foundation
import PotooInterface

public struct Game: Identifiable, Hashable, Sendable {
    public var id: TitleID
    public var name: String
    public var lastPlayed: Date?
    public var install: InstallState
    /// The cover image's file on this device; nil while it is fetched or when the host has none.
    public var cover: URL?

    public init(item: LibraryItem, install: InstallState?, records: [PlayRecord], cover: URL?) {
        id = item.entry.title
        name = item.entry.name
        lastPlayed = records.map(\.ended).max()
        self.install = install ?? InstallState(title: item.entry.title)
        self.cover = cover
    }

    public var isInstalled: Bool { install.current != nil }
}
