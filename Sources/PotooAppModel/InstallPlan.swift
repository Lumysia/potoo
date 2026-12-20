import Foundation
import PotooInterface

public struct InstallPlan: Hashable, Sendable {
    public let game: HostGame
    public let host: PersonID
    public var version: HostGame.Version?
    public var addOns: Set<Digest>
    private let mods: [ModSelection]

    public init(game: HostGame, host: PersonID) {
        self.game = game
        self.host = host
        version = game.versions.last
        addOns = Set(game.dlc.map(\.digest))
        mods = []
    }

    public init?(game: HostGame, current choice: PlayChoice, on host: PersonID? = nil) {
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
            dlc: game.dlc.map(\.digest).filter(addOns.contains),
            mods: mods,
            chosen: date
        )
    }
}
