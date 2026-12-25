import Foundation
import PotooInterface

public struct InstallPlan: Hashable, Sendable {
    public let game: HostGame
    public let host: PersonRef
    /// An engine that can't build the version isn't picked any more.
    public var version: HostGame.Version? {
        didSet { if let engine, !offers(engine) { self.engine = nil } }
    }
    public var addOns: Set<Digest>
    /// Nil builds with what the host builds with.
    public var engine: EnginePick?
    public let engines: EngineChoices
    public var mods: [ModSelection]

    public init(game: HostGame, host: PersonRef, engines: EngineChoices) {
        self.game = game
        self.host = host
        version = game.versions.last
        addOns = Set(game.dlc.map(\.digest))
        self.engines = engines
        mods = []
    }

    public init?(game: HostGame, current choice: PlayChoice, on host: PersonRef? = nil, engines: EngineChoices) {
        guard choice.title == game.title else { return nil }
        self.game = game
        self.host = host ?? choice.host
        version = game.versions.first { $0.update == choice.update } ?? game.versions.last
        addOns = Set(choice.dlc).intersection(game.dlc.map(\.digest))
        self.engines = engines
        mods = choice.mods
        engine = choice.engine.flatMap { offers($0) ? $0 : nil }
    }

    /// The engines that build the chosen version for this device.
    public var offers: [EngineOffer] { version.map(engines.offers(for:)) ?? [] }

    /// What the host builds with by itself, by name; nil when nothing it has builds this version.
    public var hostEngine: EngineOffer? { offers.first }

    /// Why this version can't be built for this device.
    public var obstacle: Reason? {
        guard let version else { return nil }
        do throws(Reason) {
            _ = try engines.engine(for: version, picking: engine)
            return nil
        } catch {
            return error
        }
    }

    private func offers(_ pick: EnginePick) -> Bool {
        version.map { engines.offers(pick, for: $0) } == true
    }

    public mutating func setMod(_ entry: WorkshopEntryID, to selections: [ModSelection]) {
        mods.removeAll { $0.entry == entry }
        mods += selections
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
            engine: engine,
            chosen: date
        )
    }
}

public struct GameSource: Identifiable, Hashable, Sendable {
    public var host: BuildHost
    public var game: HostGame
    public var engines: EngineChoices
    public var id: PersonRef { host.id }
    public var plan: InstallPlan { InstallPlan(game: game, host: host.id, engines: engines) }

    public init(host: BuildHost, game: HostGame, engines: EngineChoices) {
        self.host = host
        self.game = game
        self.engines = engines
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
