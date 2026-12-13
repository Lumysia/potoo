import Foundation
import PotooInterface

public struct Game: Identifiable, Hashable, Sendable {
    public var id: TitleID
    public var name: String
    public var lastPlayed: Date?
    public var install: InstallState

    public init(item: LibraryItem, install: InstallState?, records: [PlayRecord]) {
        id = item.entry.title
        name = item.entry.name
        lastPlayed = records.map(\.ended).max()
        self.install = install ?? InstallState(title: item.entry.title)
    }

    public var isInstalled: Bool { install.current != nil }
}
