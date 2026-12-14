import Foundation
import Observation
import PotooInterface

@Observable
public final class WorkshopModel {
    public let title: TitleID
    public private(set) var items: [WorkshopItem] = []
    public private(set) var enabled: [WorkshopEntryID] = []
    public var failure: Reason?

    private let services: AppServices

    public init(title: TitleID, services: AppServices) {
        self.title = title
        self.services = services
    }

    public func follow() async {
        let workshop = services.workshop.changes()
        let library = services.library.changes()
        await reload()
        await withTaskGroup { group in
            group.addTask { for await _ in workshop { await self.reload() } }
            group.addTask {
                for await change in library where change == .choice(self.title) { await self.reload() }
            }
        }
    }

    public func reload() async {
        items = await services.workshop.items(for: title)
        enabled = await services.library.choice(for: title)?.mods.map(\.entry) ?? []
    }

    public func isEnabled(_ item: WorkshopItem) -> Bool {
        enabled.contains(item.entry.id)
    }

    public func needsRebuild(_ item: WorkshopItem) -> Bool {
        guard let kind = services.workshopKinds[item.entry.kind] else { return false }
        return kind.effect[services.system.device.device.deviceClass.platform] == .build
    }

    public func subscribe(_ item: WorkshopItem) async {
        failure = await attempt { try await self.services.workshop.subscribe(item.entry.id) }
        await reload()
    }

    public func unsubscribe(_ item: WorkshopItem) async {
        if isEnabled(item) { await setEnabled(false, item) }
        failure = await attempt { try await self.services.workshop.unsubscribe(item.entry.id) }
        await reload()
    }

    public func setEnabled(_ isEnabled: Bool, _ item: WorkshopItem) async {
        let wanted = isEnabled ? enabled + [item.entry.id] : enabled.filter { $0 != item.entry.id }
        failure = await attempt {
            guard var choice = await self.services.library.choice(for: self.title) else { throw Reason.noPlayChoice }
            guard let build = await self.services.installer.state(of: self.title).current?.compatibility(gameplayMods: nil).gameBuild else { throw Reason.notInstalled }
            choice.mods = try await self.services.workshop.modSet(wanted, for: self.title, build: build)
            choice.chosen = Date()
            try await self.services.library.choose(choice)
        }
        await reload()
    }
}
