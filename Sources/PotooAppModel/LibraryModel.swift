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

    public struct Offer: Identifiable, Hashable, Sendable {
        public var id: TitleID { game.title }
        public var sources: [GameSource]
        public var cover: URL?

        public var game: HostGame { sources[0].game }
        public var host: BuildHost { sources[0].host }
        public var otherHosts: [BuildHost] { sources.dropFirst().map(\.host) }
    }

    public struct Shelf: Identifiable, Hashable, Sendable {
        public var id: PersonRef { host.id }
        public var host: BuildHost
        public var offers: [Offer]
    }

    public private(set) var games: [Game] = []
    public private(set) var offers: [Offer] = []
    public private(set) var isLoaded = false
    public private(set) var unreadable: Reason?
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

    public var selectedGame: Game? {
        guard let selection else { return nil }
        return shown.first { $0.id == selection }
    }

    public func select(_ title: TitleID?) {
        selection = title
    }

    public var selectedOffer: Offer? {
        guard let selection else { return nil }
        return shelves.lazy.flatMap(\.offers).first { $0.id == selection }
    }

    public func moveSelection(_ direction: GridDirection, columns: Int) {
        let sections = [shown.map(\.id)] + shelves.map { $0.offers.map(\.id) }
        selection = GridSelection.moved(from: selection, direction, columns: columns, sections: sections)
    }

    public var shelves: [Shelf] {
        guard filter == .all else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let fitting = offers.filter { query.isEmpty || $0.game.name.resolved().localizedStandardContains(query) }
        return Dictionary(grouping: fitting, by: \.host).map { Shelf(host: $0.key, offers: $0.value) }
            .sorted { $0.host.name.localizedStandardCompare($1.host.name) == .orderedAscending }
    }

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

    public var updates: [Game] {
        games.filter { $0.hasUpdate && $0.install.preparation == nil }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public var updateBatch: UpdateBatch { UpdateBatch(updates.compactMap(\.install.update)) }

    public func updateAll() async -> Reason? {
        var failure: Reason?
        for game in updates {
            let reason = await install(game.id)
            failure = failure ?? reason
        }
        await reload()
        return failure
    }

    public func install(_ title: TitleID) async -> Reason? {
        await attempt { try await self.services.installer.prepare(title, on: nil) }
    }

    public func stopPreparing(_ title: TitleID) async {
        await services.installer.cancel(title)
    }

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
