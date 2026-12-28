import Foundation
import Observation
import PotooInterface

@Observable
public final class ModsModel {
    public let title: TitleID
    public private(set) var items: [WorkshopItem] = []
    public private(set) var enabled: [WorkshopEntryID] = []
    public private(set) var build: GameBuildID?
    public private(set) var isAdding = false
    public private(set) var isSharing = false
    private var fetching: Set<WorkshopEntryID> = []
    public var failure: Reason?

    private let services: AppServices

    public init(title: TitleID, services: AppServices) {
        self.title = title
        self.services = services
    }

    public var folder: URL { services.workshop.folder(of: title) }

    public func follow() async {
        let workshop = services.workshop.changes()
        let library = services.library.changes()
        let installs = services.installer.changes()
        await reload()
        await withTaskGroup { group in
            group.addTask { for await _ in workshop { await self.reload() } }
            group.addTask {
                for await change in library where change == .choice(self.title) { await self.reload() }
            }
            group.addTask {
                for await change in installs where change == self.title { await self.reload() }
            }
        }
    }

    public func reload() async {
        items = await services.workshop.items(for: title)
        build = await services.installer.state(of: title).current?.artifact.gameBuild
        enabled = await services.library.choice(for: title)?.modEntries ?? []
        let present = enabled.filter { id in items.contains { $0.entry.id == id } }
        if present != enabled, build != nil {
            failure = await use(present)
        }
    }

    public func isEnabled(_ item: WorkshopItem) -> Bool {
        enabled.contains(item.entry.id)
    }

    public func fits(_ item: WorkshopItem) -> Bool {
        guard let build else { return true }
        return item.entry.fits(title, build: build)
    }

    public func applied(by engine: EngineID?) -> [WorkshopItem] {
        let present = items.filter(\.onDevice)
        guard let descriptor = engine.flatMap({ services.engines[$0] }) else { return present }
        return present.filter { kinds(of: $0).allSatisfy(descriptor.uses) }
    }

    public func usesMods(_ engine: EngineID?) -> Bool {
        engine.flatMap { services.engines[$0] }.map { !$0.mods.isEmpty } ?? true
    }

    public func kinds(of item: WorkshopItem) -> [WorkshopKind] {
        services.kinds(of: item.entry)
    }

    public func needsRebuild(_ item: WorkshopItem) -> Bool {
        services.changesCode(item.entry)
    }

    public func asksBeforeGetting(_ item: WorkshopItem) -> Bool {
        services.asksBeforeGetting(item.entry)
    }

    public func displacer(of item: WorkshopItem) -> WorkshopItem? {
        guard !isEnabled(item) else { return nil }
        return items.first { isEnabled($0) && item.conflicts.contains($0.id) }
    }

    public func add(from source: URL) async {
        isAdding = true
        defer { isAdding = false }
        failure = await attempt {
            let added = try await self.services.workshop.add(from: source, to: self.title)
            try await self.services.turnOnNew(added.map(\.id), for: self.title)
        }
        await reload()
    }

    public func subscribe(_ item: WorkshopItem) async {
        fetching.insert(item.entry.id)
        failure = await attempt {
            try await self.services.workshop.subscribe(item.entry.id)
            try await self.services.turnOnNew([item.entry.id], for: self.title)
        }
        fetching.remove(item.entry.id)
        await reload()
    }

    public func isFetching(_ item: WorkshopItem) -> Bool {
        fetching.contains(item.entry.id)
    }

    public var canShare: Bool {
        if case .ready = services.burrow { true } else { false }
    }

    public func share(_ item: WorkshopItem, with audience: Audience) async -> Bool {
        isSharing = true
        defer { isSharing = false }
        failure = await attempt { try await self.services.workshop.publish(item.entry.id, to: audience) }
        return failure == nil
    }

    public func remove(_ item: WorkshopItem) async {
        if isEnabled(item) { await setEnabled(false, item) }
        failure = await attempt { try await self.services.workshop.remove(item.entry.id) }
        await reload()
    }

    public func setEnabled(_ isEnabled: Bool, _ item: WorkshopItem) async {
        failure = await use(isEnabled ? enabled + [item.entry.id] : enabled.filter { $0 != item.entry.id })
        await reload()
    }

    private func use(_ wanted: [WorkshopEntryID]) async -> Reason? {
        await attempt { try await self.services.useMods(wanted, for: self.title) }
    }
}
