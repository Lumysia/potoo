import Foundation
import Observation
import PotooInterface

@Observable
public final class InstallOptionsModel {
    public let title: TitleID
    public private(set) var install: InstallState?
    public private(set) var storage: GameStorage?
    public private(set) var records: StoredGameRecords?
    public private(set) var chosen: InstallPlan?
    public private(set) var source: BuildHost?
    /// What the installed build was made with.
    public private(set) var builtWith: InstalledEngine?
    public private(set) var otherSources: [Source] = []
    public var plan: InstallPlan?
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

    /// Only what the game is built from counts: a mod that replaces files is saved as it is turned on or off.
    public var hasChanges: Bool {
        guard var plan else { return false }
        guard var chosen else { return true }
        let built = (Set(plan.mods.filter { mods.rebuilds($0.kind) }), Set(chosen.mods.filter { mods.rebuilds($0.kind) }))
        plan.mods = []
        chosen.mods = []
        return plan != chosen || built.0 != built.1
    }

    public func isEnabled(_ item: WorkshopItem) -> Bool {
        plan?.mods.contains { $0.entry == item.entry.id } ?? mods.isEnabled(item)
    }

    public func setEnabled(_ isOn: Bool, _ item: WorkshopItem) async {
        let entry = item.entry.id
        guard !mods.needsRebuild(item) else {
            plan?.setMod(entry, to: isOn ? item.entry.selections : [])
            return
        }
        await mods.setEnabled(isOn, item)
        if let problem = mods.failure {
            failure = problem
            mods.failure = nil
        }
        let saved = await services.library.choice(for: title)?.mods.filter { $0.entry == entry } ?? []
        plan?.setMod(entry, to: saved)
        chosen?.setMod(entry, to: saved)
    }

    public var canRollBack: Bool {
        install?.fallback != nil && install?.awaitingFirstLaunch == true
    }

    public func load() async {
        guard let item = await services.library.item(title) else { return }
        await reloadInstall()
        let hosts = await services.buildClient.hosts()
        source = item.choice.flatMap { choice in hosts.first { $0.id == choice.host } }
        otherSources = await Self.sources(of: title, offering: item.choice, among: hosts, services: services)
        let catalog = if let choice = item.choice { await services.buildClient.catalog(of: choice.host) } else { nil as HostCatalog? }
        builtWith = install?.current.map { build in
            let made = build.artifact.builtWith
            return InstalledEngine(name: services.engines[made.engine]?.name ?? made.engine.rawValue, version: (catalog?.engines ?? []).versionName(of: made), commit: made.commit)
        }
        guard let choice = item.choice, let catalog, let hostGame = catalog.games.first(where: { $0.title == title }) else {
            chosen = nil
            plan = nil
            return
        }
        chosen = InstallPlan(game: hostGame, current: choice, engines: services.engineChoices(in: catalog))
        plan = chosen
    }

    public func apply() async {
        guard var plan, hasChanges else { return }
        let kept = Set(chosen?.mods ?? [])
        failure = await attempt {
            if Set(plan.mods) != kept {
                guard let build = await self.services.installer.state(of: self.title).current?.artifact.gameBuild else { throw Reason.notInstalled }
                plan.mods = try await self.services.workshop.modSet(ModsModel.entries(of: plan.mods), for: self.title, build: build)
            }
            try await self.services.library.choose(plan.choice())
        }
        guard failure == nil else { return }
        self.plan = plan
        chosen = plan
    }

    public func use(_ source: Source) async {
        guard source.blocker == nil else { return }
        failure = await attempt { try await self.services.library.choose(source.plan.choice()) }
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
