import Foundation
import PotooInterface

public struct InstallPlan: Hashable, Sendable {
    public let game: HostGame
    public let host: PersonRef
    public var version: HostGame.Version?
    public var addOns: Set<Digest>
    private let mods: [ModSelection]

    public init(game: HostGame, host: PersonRef) {
        self.game = game
        self.host = host
        version = game.versions.last
        addOns = Set(game.dlc.map(\.digest))
        mods = []
    }

    public init?(game: HostGame, current choice: PlayChoice, on host: PersonRef? = nil) {
        guard choice.title == game.title else { return nil }
        self.game = game
        self.host = host ?? choice.host
        version = game.versions.first { $0.update == choice.update } ?? game.versions.last
        addOns = Set(choice.dlc).intersection(game.dlc.map(\.digest))
        mods = choice.mods
    }

    public func choice(at date: Date = Date()) -> PlayChoice {
        PlayChoice(
            title: game.title,
            host: host,
            base: game.base,
            update: version?.update,
            versionNumber: version?.number,
            dlc: game.dlc.map(\.digest).filter(addOns.contains),
            mods: mods,
            chosen: date
        )
    }
}

public struct GameSource: Identifiable, Hashable, Sendable {
    public var host: BuildHost
    public var game: HostGame
    public var id: PersonRef { host.id }
    public var plan: InstallPlan { InstallPlan(game: game, host: host.id) }

    public init(host: BuildHost, game: HostGame) {
        self.host = host
        self.game = game
    }
}

public struct GameOffer: Identifiable, Hashable, Sendable {
    public var id: TitleID { game.title }
    public var sources: [GameSource]
    public var cover: URL?

    public var game: HostGame { sources[0].game }
    public var host: BuildHost { sources[0].host }
    public var otherHosts: [BuildHost] { sources.dropFirst().map(\.host) }
}

extension [GameSource] {
    var newestFirst: [GameSource] {
        sorted { a, b in
            let (x, y) = (a.game.versions.last?.number ?? 0, b.game.versions.last?.number ?? 0)
            return x != y ? x > y : a.host.name.localizedStandardCompare(b.host.name) == .orderedAscending
        }
    }
}
