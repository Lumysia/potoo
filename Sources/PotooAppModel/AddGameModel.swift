import Foundation
import Observation
import PotooInterface

@Observable
public final class AddGameModel {
    public struct Shelf: Identifiable, Hashable, Sendable {
        public var id: PersonID { host.id }
        public var host: BuildHost
        public var games: [HostGame]
        public var hasCatalog: Bool
    }

    public private(set) var shelves: [Shelf] = []
    /// Games already in the library; they stay on every shelf that has them, marked as such.
    public private(set) var owned: Set<TitleID> = []
    public private(set) var isLoaded = false
    public var failure: Reason?

    private let services: AppServices

    public init(services: AppServices) {
        self.services = services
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
        for host in await services.buildClient.hosts() {
            let catalog = await services.buildClient.catalog(of: host.id)
            let games = (catalog?.games ?? []).sorted { $0.name.resolved().localizedStandardCompare($1.name.resolved()) == .orderedAscending }
            shelves.append(Shelf(host: host, games: games, hasCatalog: catalog != nil))
        }
        self.shelves = shelves.sorted { $0.host.name.localizedStandardCompare($1.host.name) == .orderedAscending }
        isLoaded = true
    }

    /// Every host's copy of a game, the one on `host` first and the others newest first.
    public func sources(of title: TitleID, first host: PersonID) -> [GameSource] {
        let all = shelves.compactMap { shelf in shelf.games.first { $0.title == title }.map { GameSource(host: shelf.host, game: $0) } }
        return all.filter { $0.id == host } + all.filter { $0.id != host }.newestFirst
    }

    public func add(_ plan: InstallPlan) async -> Bool {
        failure = await attempt {
            try await self.services.library.add(plan.game, from: plan.host)
            try await self.services.library.choose(plan.choice())
            try await self.services.installer.prepare(plan.game.title, on: nil)
        }
        return failure == nil
    }
}
