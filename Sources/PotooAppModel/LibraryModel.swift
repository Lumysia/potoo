import Foundation
import Observation
import PotooInterface

@Observable
public final class LibraryModel {
    public enum Filter: String, Hashable, Sendable, CaseIterable {
        case all
        case installed
    }

    public enum Order: String, Hashable, Sendable, CaseIterable {
        case recent
        case name
    }

    /// A game the person's build hosts have that isn't in the library yet: listed once with the
    /// library's own games under the host with the newest version, and getting it adds, builds
    /// and installs it from whichever of `sources` the player picks.
    public struct Offer: Identifiable, Hashable, Sendable {
        public var id: TitleID { game.title }
        public var sources: [GameSource]
        public var cover: URL?

        public var game: HostGame { sources[0].game }
        public var host: BuildHost { sources[0].host }
        public var otherHosts: [BuildHost] { sources.dropFirst().map(\.host) }
    }

    /// One host's offers, as the library shows them together.
    public struct Shelf: Identifiable, Hashable, Sendable {
        public var id: PersonID { host.id }
        public var host: BuildHost
        public var offers: [Offer]
    }

    public private(set) var games: [Game] = []
    public private(set) var offers: [Offer] = []
    public private(set) var isLoaded = false
    /// Why the games couldn't be read the last time; the ones read before stay shown.
    public private(set) var unreadable: Reason?
    /// Whether there is nothing to show yet: no game here and none a host offers.
    public var isEmpty: Bool { games.isEmpty && offers.isEmpty }
    public var searchText = ""
    public var filter = Filter.all
    public var order = Order.recent
    public private(set) var selection: TitleID?

    private let services: AppServices

    public init(services: AppServices) {
        self.services = services
    }

    public var shown: [Game] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return games.filter { game in
            (filter == .all || game.isInstalled) && (query.isEmpty || game.name.localizedStandardContains(query))
        }.sorted(by: order.areInIncreasingOrder)
    }

    /// The game the player pointed at or moved to in the grid, when it is still shown.
    public var selectedGame: Game? {
        guard let selection else { return nil }
        return shown.first { $0.id == selection }
    }

    public func select(_ title: TitleID?) {
        selection = title
    }

    /// The offer the player moved to, when it is still shown.
    public var selectedOffer: Offer? {
        guard let selection else { return nil }
        return shelves.lazy.flatMap(\.offers).first { $0.id == selection }
    }

    /// Moves the selection through the shown games and then each host's offers, laid out
    /// `columns` to a row; with nothing selected, or the selection filtered out, it starts at the first.
    public func moveSelection(_ direction: GridDirection, columns: Int) {
        let sections = [shown.map(\.id)] + shelves.map { $0.offers.map(\.id) }
        selection = GridSelection.moved(from: selection, direction, columns: columns, sections: sections)
    }

    /// The offers that fit the search, by host; none while only installed games are shown.
    public var shelves: [Shelf] {
        guard filter == .all else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let fitting = offers.filter { query.isEmpty || $0.game.name.resolved().localizedStandardContains(query) }
        return Dictionary(grouping: fitting, by: \.host).map { Shelf(host: $0.key, offers: $0.value) }
            .sorted { $0.host.name.localizedStandardCompare($1.host.name) == .orderedAscending }
    }

    /// Adds an offered game with the chosen version and add-ons and starts preparing it here;
    /// returns why it couldn't.
    public func get(_ plan: InstallPlan) async -> Reason? {
        let failure = await attempt {
            try await self.services.library.add(plan.game, from: plan.host)
            try await self.services.library.choose(plan.choice())
            try await self.services.installer.prepare(plan.game.title, on: nil)
        }
        await reload()
        return failure
    }

    public func follow() async {
        let library = services.library.changes()
        let installer = services.installer.changes()
        let covers = services.covers.changes()
        let catalogs = services.buildClient.changes()
        let sessions = services.sessions.changes()
        await reload()
        await withTaskGroup { group in
            group.addTask { for await _ in library { await self.reload() } }
            group.addTask { for await _ in installer { await self.reload() } }
            group.addTask { for await _ in covers { await self.reload() } }
            group.addTask {
                for await change in catalogs where change != .status { await self.reload() }
            }
            group.addTask {
                for await change in sessions {
                    if case .ended = change { await self.reload() }
                }
            }
        }
    }

    /// The installed games whose host now makes a newer build, by name.
    public var updates: [Game] {
        games.filter(\.hasUpdate).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// What `updateAll()` would take on now.
    public var updateBatch: UpdateBatch { UpdateBatch(updates.compactMap(\.install.update)) }

    /// Asks for the newer build of every game that has one; each keeps playing its installed
    /// build until its new one is in. Returns the first reason one couldn't start.
    public func updateAll() async -> Reason? {
        var failure: Reason?
        for game in updates {
            let reason = await install(game.id)
            failure = failure ?? reason
        }
        await reload()
        return failure
    }

    /// Starts preparing a game on this device; returns why it couldn't start.
    public func install(_ title: TitleID) async -> Reason? {
        await attempt { try await self.services.installer.prepare(title, on: nil) }
    }

    /// Stops preparing a game on this device only; what is installed stays as it is.
    public func stopPreparing(_ title: TitleID) async {
        await services.installer.cancel(title)
    }

    /// Takes a game off this device: its install first (a download in flight is cancelled, the
    /// files and the engine's cache are freed, this device stops wanting it), then its place in
    /// the library. Returns why it couldn't; a game that is running is refused. Saves stay in
    /// iCloud, and the player's collections stay, since they belong to the player and sync to
    /// their other devices.
    public func remove(_ title: TitleID) async -> Reason? {
        let failure = await attempt {
            if await self.services.sessions.current()?.title == title { throw Reason.gameRunning }
            try await self.services.installer.delete(title)
            do throws(Reason) {
                try await self.services.library.remove(title)
            } catch {
                if error != .notFound { throw error }
            }
        }
        await reload()
        return failure
    }

    public func reload() async {
        async let states = services.installer.states()
        let items: [LibraryItem], records: [PlayRecord]
        switch await outcome({ () async throws(Reason) in (try await self.services.library.items(), try await self.services.sessions.records(of: nil)) }) {
        case .success(let read):
            (items, records) = read
            unreadable = nil
        case .failure(let reason):
            unreadable = reason
            isLoaded = true
            return
        }
        let installs = Dictionary(await states.map { ($0.title, $0) }, uniquingKeysWith: { first, _ in first })
        let played = Dictionary(grouping: records, by: \.title)
        var games: [Game] = []
        for item in items {
            let title = item.entry.title
            let images = services.covers
            games.append(Game(item: item, install: installs[title], records: played[title] ?? [], cover: await images.cover(of: item), banner: await images.banner(of: item)))
        }
        self.games = games
        let owned = Set(games.map(\.id))
        var found: [TitleID: [GameSource]] = [:]
        for host in await services.buildClient.hosts() {
            for game in await services.buildClient.catalog(of: host.id)?.games ?? [] where !owned.contains(game.title) {
                found[game.title, default: []].append(GameSource(host: host, game: game))
            }
        }
        var offers: [Offer] = []
        for sources in found.values.map(\.newestFirst) {
            offers.append(Offer(sources: sources, cover: await services.covers.cover(of: sources[0].game, from: sources[0].host.id)))
        }
        self.offers = offers.sorted { $0.game.name.resolved().localizedStandardCompare($1.game.name.resolved()) == .orderedAscending }
        isLoaded = true
    }
}

extension LibraryModel.Order {
    func areInIncreasingOrder(_ a: Game, _ b: Game) -> Bool {
        switch self {
        case .recent:
            switch (a.lastPlayed, b.lastPlayed) {
            case let (a?, b?) where a != b: return a > b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        case .name:
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}
