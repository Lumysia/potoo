import Foundation
import Observation
import PotooInterface

@Observable
public final class AddGameModel {
    public struct Shelf: Identifiable, Hashable, Sendable {
        public var id: PersonRef { host.id }
        public var host: BuildHost
        public var catalog: HostCatalog?
        public var games: [HostGame]
        /// What the host can't build yet.
        public var waiting: [WaitingGames] = []
        public var hasCatalog: Bool { catalog != nil }
    }

    public private(set) var shelves: [Shelf] = []
    public private(set) var owned: Set<TitleID> = []
    public private(set) var isLoaded = false
    public private(set) var isTakingFiles = false
    public var searchText = ""
    public var failure: Reason?

    private let services: AppServices

    public init(services: AppServices) {
        self.services = services
    }

    public var isSearching: Bool { !SearchQuery(searchText).isEmpty }

    public var shown: [Shelf] {
        let query = SearchQuery(searchText)
        guard !query.isEmpty else { return shelves }
        return shelves.compactMap { shelf in
            var shelf = shelf
            shelf.games.removeAll { !query.matches($0.name.resolved()) }
            shelf.waiting = shelf.waiting.compactMap { $0.matching(query) }
            return shelf.games.isEmpty && shelf.waiting.isEmpty ? nil : shelf
        }
    }

    /// Endings of the game files this device can add by itself; empty where it can't.
    public var fileEndings: [String] { services.gameFiles?.fileEndings.sorted() ?? [] }

    public func add(_ files: [URL]) async -> Bool {
        guard let gameFiles = services.gameFiles, !files.isEmpty, !isTakingFiles else { return false }
        isTakingFiles = true
        defer { isTakingFiles = false }
        failure = await attempt { try await self.services.add(files, through: gameFiles) }
        return failure == nil
    }

    public func follow() async {
        let client = services.buildClient.changes()
        let library = services.library.changes()
        await reload()
        await withTaskGroup { group in
            group.addTask { for await _ in client { await self.reload() } }
            group.addTask { for await _ in library { await self.reload() } }
        }
    }

    public func reload() async {
        switch await outcome({ () async throws(Reason) in try await self.services.library.items() }) {
        case .success(let items): owned = Set(items.map(\.entry.title))
        case .failure(let reason): failure = reason
        }
        var shelves: [Shelf] = []
        let here = await services.thisMacHost()
        for host in await services.buildClient.hosts() {
            let catalog = await services.buildClient.catalog(of: host.id)
            let games = (catalog?.games ?? []).sorted { $0.name.resolved().localizedStandardCompare($1.name.resolved()) == .orderedAscending }
            shelves.append(Shelf(host: host, catalog: catalog, games: games, waiting: WaitingGames.from(catalog, of: host, here: here)))
        }
        self.shelves = shelves.sorted { $0.host.name.localizedStandardCompare($1.host.name) == .orderedAscending }
        isLoaded = true
    }

    public func sources(of title: TitleID, first host: PersonRef) -> [GameSource] {
        let all = shelves.compactMap { shelf in shelf.games.first { $0.title == title }.flatMap { source(of: $0, on: shelf) } }
        return all.filter { $0.id == host } + all.filter { $0.id != host }.newestFirst
    }

    private func source(of game: HostGame, on shelf: Shelf) -> GameSource? {
        shelf.catalog.map { GameSource(host: shelf.host, game: game, engines: services.engineChoices(in: $0)) }
    }

    public func add(_ plan: InstallPlan) async -> Bool {
        failure = await attempt { try await self.services.get(plan) }
        return failure == nil
    }
}
