import Foundation
import PotooInterface

nonisolated public struct Game: Identifiable, Hashable, Sendable {
    public var id: TitleID
    public var name: String
    public var lastPlayed: Date?
    public var install: InstallState
    public var cover: URL?
    public var banner: URL?

    public init(item: LibraryItem, install: InstallState?, records: [PlayRecord], cover: URL?, banner: URL? = nil) {
        id = item.entry.title
        name = item.entry.name.resolved()
        lastPlayed = records.map(\.ended).max()
        self.install = install ?? InstallState(title: item.entry.title)
        self.cover = cover
        self.banner = banner
    }

    @MainActor public init(offer: GameOffer, records: [PlayRecord], banner: URL?) {
        id = offer.id
        name = offer.game.name.resolved()
        lastPlayed = records.map(\.ended).max()
        install = InstallState(title: offer.id)
        cover = offer.cover
        self.banner = banner
    }

    public var isInstalled: Bool { install.current != nil }

    public var hasUpdate: Bool { install.update != nil }

    public enum MainAction: Hashable, Sendable {
        case play
        case install
        case stop(isStoppable: Bool)
        case view

        public var isEnabled: Bool {
            if case .stop(let isStoppable) = self { isStoppable } else { true }
        }
    }

    public var mainAction: MainAction {
        if let preparation = install.preparation, preparation.isWorking { return .stop(isStoppable: preparation.canStop) }
        if install.launch.isAvailable { return .play }
        return isInstalled || install.preparation != nil ? .view : .install
    }

    public var canPlayWhilePreparing: Bool {
        if case .stop = mainAction { install.launch.isAvailable } else { false }
    }
}
