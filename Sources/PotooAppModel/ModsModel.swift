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
        enabled = Self.entries(of: await services.library.choice(for: title))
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

    /// The mods on this device that `engine` can use; all of them while the engine isn't known.
    public func applied(by engine: EngineID?) -> [WorkshopItem] {
        let present = items.filter(\.onDevice)
        guard let descriptor = engine.flatMap({ services.engines[$0] }) else { return present }
        return present.filter { kinds(of: $0).allSatisfy(descriptor.uses) }
    }

    public func usesMods(_ engine: EngineID?) -> Bool {
        engine.flatMap { services.engines[$0] }.map { !$0.mods.isEmpty } ?? true
    }

    public func kinds(of item: WorkshopItem) -> [WorkshopKind] {
        item.entry.parts.compactMap { services.workshopKinds[$0.kind] }
    }

    public func needsRebuild(_ item: WorkshopItem) -> Bool {
        let platform = services.system.device.device.deviceClass.platform
        return kinds(of: item).contains { $0.effect[platform] == .build }
    }

    public func add(from source: URL) async {
        isAdding = true
        defer { isAdding = false }
        do {
            let added = try await services.workshop.add(from: source, to: title)
            if added.contains(where: { enabled.contains($0.id) }) {
                failure = await use(enabled)
            }
        } catch {
            failure = Reason(error)
        }
        await reload()
    }

    public func subscribe(_ item: WorkshopItem) async {
        fetching.insert(item.entry.id)
        failure = await attempt { try await self.services.workshop.subscribe(item.entry.id) }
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
        await attempt {
            guard var choice = await self.services.library.choice(for: self.title) else { throw Reason.noPlayChoice }
            guard let build = await self.services.installer.state(of: self.title).current?.artifact.gameBuild else { throw Reason.notInstalled }
            choice.mods = try await self.services.workshop.modSet(wanted, for: self.title, build: build)
            choice.chosen = Date()
            try await self.services.library.choose(choice)
        }
    }

    private static func entries(of choice: PlayChoice?) -> [WorkshopEntryID] {
        var seen: Set<WorkshopEntryID> = []
        return (choice?.mods ?? []).map(\.entry).filter { seen.insert($0).inserted }
    }
}
