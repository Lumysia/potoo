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
        case starting
        case bringForward
        case showRoom(RoomRef)

        public var isEnabled: Bool {
            switch self {
            case .stop(let isStoppable): isStoppable
            case .starting: false
            case .play, .install, .view, .bringForward, .showRoom: true
            }
        }
    }

    public func mainAction(now: NowPlaying?) -> MainAction {
        if let now, now.title == id {
            if now.isRunning { return now.isStarting ? .starting : .bringForward }
            if let room = now.room { return .showRoom(room.id) }
        }
        if let preparation = install.preparation, preparation.isWorking { return .stop(isStoppable: preparation.canStop) }
        if install.launch.isAvailable { return .play }
        return isInstalled || install.preparation != nil ? .view : .install
    }

    public func coverAction(now: NowPlaying?) -> MainAction {
        switch mainAction(now: now) {
        case .stop where install.launch.isAvailable: .play
        case .install, .stop: .view
        case let action: action
        }
    }

    public var canPlayWhilePreparing: Bool {
        install.preparation?.isWorking == true && install.launch.isAvailable
    }
}
