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
        let owned = Set(await services.library.items().filter { !$0.entry.removed }.map(\.entry.title))
        var shelves: [Shelf] = []
        for host in await services.buildClient.hosts() {
            let catalog = await services.buildClient.catalog(of: host.id)
            let games = (catalog?.games ?? []).filter { !owned.contains($0.title) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            shelves.append(Shelf(host: host, games: games, hasCatalog: catalog != nil))
        }
        self.shelves = shelves.sorted { $0.host.name.localizedStandardCompare($1.host.name) == .orderedAscending }
        isLoaded = true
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
