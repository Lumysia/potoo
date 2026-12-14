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

    public private(set) var games: [Game] = []
    public private(set) var isLoaded = false
    public var filter = Filter.all
    public var order = Order.recent
    public var searchText = ""
    public var failure: Reason?

    private let services: AppServices

    public init(services: AppServices) {
        self.services = services
    }

    public var isFiltering: Bool { filter != .all || !query.isEmpty }

    public var shown: [Game] {
        games.filter { game in
            (filter == .all || game.isInstalled) && (query.isEmpty || game.name.localizedStandardContains(query))
        }
        .sorted(by: order.areInIncreasingOrder)
    }

    public var featured: Game? {
        guard !isFiltering, order == .recent, let first = shown.first, first.lastPlayed != nil else { return nil }
        return first
    }

    public var grid: [Game] {
        let shown = shown
        guard let featured else { return shown }
        return shown.filter { $0.id != featured.id }
    }

    private var query: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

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
                for await change in catalogs {
                    if case .catalog = change { await self.reload() }
                }
            }
            group.addTask {
                for await change in sessions {
                    if case .ended = change { await self.reload() }
                }
            }
        }
    }

    public func install(_ title: TitleID) async {
        failure = await attempt { try await self.services.installer.prepare(title, on: nil) }
    }

    public func reload() async {
        async let items = services.library.items()
        async let states = services.installer.states()
        async let records = services.sessions.records(of: nil)
        let installs = Dictionary(await states.map { ($0.title, $0) }, uniquingKeysWith: { first, _ in first })
        let played = Dictionary(grouping: await records, by: \.title)
        var games: [Game] = []
        for item in await items where !item.entry.removed {
            let title = item.entry.title
            games.append(Game(item: item, install: installs[title], records: played[title] ?? [], cover: await services.covers.cover(of: item)))
        }
        self.games = games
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
