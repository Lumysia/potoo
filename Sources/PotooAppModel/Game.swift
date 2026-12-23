import Foundation
import PotooInterface

nonisolated public struct Game: Identifiable, Hashable, Sendable {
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
        name = item.entry.name.resolved()
        lastPlayed = records.map(\.ended).max()
        self.install = install ?? InstallState(title: item.entry.title)
        self.cover = cover
        self.banner = banner
    }

    public var isInstalled: Bool { install.current != nil }

    /// Whether the game's host now makes a newer build than the one installed.
    public var hasUpdate: Bool { install.update != nil }

    /// What a game's main button does wherever one is shown: Home, the Library, the game's page
    /// and the Game menu all follow it.
    public enum MainAction: Hashable, Sendable {
        case play
        case install
        /// A preparation is under way. The button is its control, as an app being updated in an
        /// app store shows, and the game can't be started from it until the preparation ends.
        case stop(isStoppable: Bool)
        case view

        /// Whether the button can be pressed: not while the downloaded build is being laid out,
        /// which can't be stopped.
        public var isEnabled: Bool {
            if case .stop(let isStoppable) = self { isStoppable } else { true }
        }
    }

    public var mainAction: MainAction {
        if let preparation = install.preparation, preparation.isWorking { return .stop(isStoppable: preparation.canStop) }
        if install.launch.isAvailable { return .play }
        return isInstalled || install.preparation != nil ? .view : .install
    }

    /// Whether the installed build can be started while a newer one is prepared: it stays
    /// there until the new one is in, so a menu can still offer it.
    public var canPlayWhilePreparing: Bool {
        if case .stop = mainAction { install.launch.isAvailable } else { false }
    }
}
