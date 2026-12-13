import Foundation
import Observation
import PotooInterface

@Observable
public final class LibraryModel {
    public struct Game: Identifiable, Hashable, Sendable {
        public var id: TitleID
        public var name: String
        public var lastPlayed: Date?
        public var install: InstallState

        public var isInstalled: Bool { install.current != nil }
    }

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
        await reload()
        await withTaskGroup { group in
            group.addTask { for await _ in self.services.library.changes() { await self.reload() } }
            group.addTask { for await _ in self.services.installer.changes() { await self.reload() } }
            group.addTask {
                for await change in self.services.sessions.changes() {
                    if case .ended = change { await self.reload() }
                }
            }
        }
    }

    public func reload() async {
        async let items = services.library.items()
        async let states = services.installer.states()
        async let records = services.sessions.records(of: nil)
        let installs = Dictionary(await states.map { ($0.title, $0) }, uniquingKeysWith: { first, _ in first })
        var lastPlayed: [TitleID: Date] = [:]
        for record in await records {
            lastPlayed[record.title] = max(lastPlayed[record.title] ?? record.ended, record.ended)
        }
        games = await items.filter { !$0.entry.removed }.map { item in
            Game(
                id: item.entry.title,
                name: item.entry.name,
                lastPlayed: lastPlayed[item.entry.title],
                install: installs[item.entry.title] ?? InstallState(title: item.entry.title)
            )
        }
        isLoaded = true
    }
}

extension LibraryModel.Order {
    func areInIncreasingOrder(_ a: LibraryModel.Game, _ b: LibraryModel.Game) -> Bool {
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
