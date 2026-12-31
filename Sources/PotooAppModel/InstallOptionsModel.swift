import Foundation
import Observation
import PotooInterface

@Observable
public final class InstallOptionsModel {
    public let title: TitleID
    public private(set) var install: InstallState?
    public private(set) var storage: GameStorage?
    public private(set) var records: StoredGameRecords?
    public private(set) var source: BuildHost?
    public private(set) var builtWith: InstalledEngine?
    /// What the version one can go back to was made with.
    public private(set) var previousBuiltWith: InstalledEngine?
    public private(set) var unavailable: [Capability] = []
    public private(set) var otherSources: [Source] = []
    public private(set) var plan: InstallPlan?
    public let mods: ModsModel
    public private(set) var isVerifying = false
    public var failure: Reason?

    public struct InstalledEngine: Hashable, Sendable {
        public var name: String
        public var version: String
        public var commit: String
    }

    public struct Source: Identifiable, Hashable, Sendable {
        public var host: BuildHost
        public var plan: InstallPlan
        public var blocker: Blocker?
        public var id: PersonRef { host.id }
        public var version: HostGame.Version? { plan.version }
    }

    public enum Blocker: Hashable, Sendable {
        case olderVersion
        case unknownVersion
        case missingAddOns
    }

    private let services: AppServices

    public init(title: TitleID, services: AppServices) {
        self.title = title
        self.services = services
        mods = ModsModel(title: title, services: services)
    }

    public var update: GameUpdate? {
        install?.preparation?.isWorking == true ? nil : install?.update
    }

    public var canRollBack: Bool {
        install?.fallback != nil && install?.awaitingFirstLaunch == true
    }

    public func follow() async {
        let library = services.library.changes()
        let installs = services.installer.changes()
        await load()
        await withTaskGroup { group in
            group.addTask {
                for await change in library where change == .choice(self.title) { await self.load() }
            }
            group.addTask {
                for await change in installs where change == self.title { await self.load() }
            }
        }
    }

    public func load() async {
        guard let item = await services.library.item(title) else { return }
        await reloadInstall()
        let hosts = await services.buildClient.hosts()
        source = item.choice.flatMap { choice in hosts.first { $0.id == choice.host } }
        otherSources = await Self.sources(of: title, offering: item.choice, among: hosts, services: services)
        let catalog = if let choice = item.choice { await services.buildClient.catalog(of: choice.host) } else { nil as HostCatalog? }
        let described = { (made: BuildEngine) in
            InstalledEngine(name: self.services.engines[made.engine]?.name ?? made.engine.rawValue, version: (catalog?.engines ?? []).versionName(of: made), commit: made.commit)
        }
        builtWith = (install?.current?.artifact.builtWith).map(described)
        previousBuiltWith = (install?.fallback?.artifact.builtWith).map(described)
        unavailable = await services.capabilities(of: title).map { has in [.cheats, .amiibo].filter { !has.contains($0) } } ?? []
        guard let choice = item.choice, let catalog, let hostGame = catalog.games.first(where: { $0.title == title }) else {
            plan = nil
            return
        }
        plan = InstallPlan(game: hostGame, current: choice, engines: services.engineChoices(in: catalog))
    }

    public func choose(_ new: InstallPlan) async {
        plan = new
        guard new.obstacle == nil else { return }
        failure = await attempt {
            let saved = await self.services.library.choice(for: self.title)
            var choice = new.choice()
            choice.mods = saved?.mods ?? choice.mods
            if var saved {
                saved.chosen = choice.chosen
                if saved == choice { return }
            }
            try await self.services.library.choose(choice)
        }
        if failure != nil { await load() }
    }

    public func updateGame() async {
        failure = await attempt { try await self.services.installer.prepare(self.title, on: nil) }
        await reloadInstall()
    }

    public func use(_ source: Source) async {
        guard source.blocker == nil else { return }
        failure = await attempt {
            try await self.services.library.choose(source.plan.choice())
            try await self.services.installer.prepare(self.title, on: nil)
        }
        await load()
    }

    public func rollBack() async {
        failure = await attempt { try await self.services.installer.rollBack(self.title) }
        await reloadInstall()
    }

    public func removePreviousVersion() async {
        guard let offer = storage?.previousVersion else { return }
        failure = await attempt { try await self.services.installer.reclaim(offer) }
        await reloadInstall()
    }

    public func deleteRecords() async {
        failure = await attempt { try await self.services.records.delete(of: self.title) }
        records = await services.records.stored(of: title)
    }

    public func clearCaches() async {
        guard let offer = storage?.caches else { return }
        failure = await attempt { try await self.services.installer.reclaim(offer) }
        await reloadInstall()
    }

    public func verify() async {
        isVerifying = true
        defer { isVerifying = false }
        failure = await attempt { try await self.services.installer.verify(self.title) }
    }

    static func sources(of title: TitleID, offering choice: PlayChoice?, among hosts: [BuildHost], services: AppServices) async -> [Source] {
        guard let choice else { return [] }
        var games: [(host: BuildHost, game: HostGame, engines: EngineChoices)] = []
        for host in hosts {
            guard let catalog = await services.buildClient.catalog(of: host.id), let game = catalog.games.first(where: { $0.title == title && $0.base == choice.base }) else { continue }
            games.append((host, game, services.engineChoices(in: catalog)))
        }
        let installed = choice.versionNumber ?? games.lazy.compactMap { $0.game.versions.first { $0.update == choice.update }?.number }.first
        var found: [Source] = []
        for (host, game, engines) in games where host.id != choice.host {
            guard let plan = InstallPlan(game: game, current: choice, on: host.id, engines: engines) else { continue }
            found.append(Source(host: host, plan: plan, blocker: blocker(plan, game: game, choice: choice, installed: installed)))
        }
        return found.sorted { $0.host.name.localizedStandardCompare($1.host.name) == .orderedAscending }
    }

    private static func blocker(_ plan: InstallPlan, game: HostGame, choice: PlayChoice, installed: Int64?) -> Blocker? {
        if !Set(choice.dlc).isSubset(of: Set(game.dlc.map(\.digest))) { return .missingAddOns }
        if plan.version?.update == choice.update { return nil }
        guard let installed, let number = plan.version?.number else { return .unknownVersion }
        return number < installed ? .olderVersion : nil
    }

    private func reloadInstall() async {
        install = await services.installer.state(of: title)
        records = await services.records.stored(of: title)
        storage = GameStorage(offers: await services.installer.reclaimable().filter { $0.title == title })
    }
}
