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
    public private(set) var otherSources: [Source] = []
    public var plan: InstallPlan?
    public private(set) var isVerifying = false
    public var failure: Reason?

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
    }

    public var hasChanges: Bool { plan != nil && plan != chosen }

    public var canRollBack: Bool {
        install?.fallback != nil && install?.awaitingFirstLaunch == true
    }

    public func load() async {
        guard let item = await services.library.item(title) else { return }
        await reloadInstall()
        let hosts = await services.buildClient.hosts()
        source = item.choice.flatMap { choice in hosts.first { $0.id == choice.host } }
        otherSources = await Self.sources(of: title, offering: item.choice, among: hosts, in: services.buildClient)
        guard let choice = item.choice, let hostGame = await services.buildClient.catalog(of: choice.host)?.games.first(where: { $0.title == title }) else {
            chosen = nil
            plan = nil
            return
        }
        chosen = InstallPlan(game: hostGame, current: choice)
        plan = chosen
    }

    public func apply() async {
        guard let plan, hasChanges else { return }
        failure = await attempt { try await self.services.library.choose(plan.choice()) }
        if failure == nil { chosen = plan }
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

    static func sources(of title: TitleID, offering choice: PlayChoice?, among hosts: [BuildHost], in client: any BuildServiceClient) async -> [Source] {
        guard let choice else { return [] }
        var games: [(BuildHost, HostGame)] = []
        for host in hosts {
            guard let game = await client.catalog(of: host.id)?.games.first(where: { $0.title == title && $0.base == choice.base }) else { continue }
            games.append((host, game))
        }
        let installed = choice.versionNumber ?? games.lazy.compactMap { $0.1.versions.first { $0.update == choice.update }?.number }.first
        var found: [Source] = []
        for (host, game) in games where host.id != choice.host {
            guard let plan = InstallPlan(game: game, current: choice, on: host.id) else { continue }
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
