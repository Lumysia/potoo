import Foundation
import Observation
import PotooInterface

/// A game's mods page: the mods on this device for the game and which of them it uses. Using a
/// mod changes the game's play choice, so one that changes the game's code prepares it again.
@Observable
public final class ModsModel {
    public let title: TitleID
    public private(set) var items: [WorkshopItem] = []
    public private(set) var enabled: [WorkshopEntryID] = []
    /// The installed build's id; nil while the game isn't on this device, when no mod can be used.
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

    /// Where this game's mods lie, for showing the folder.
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

    /// Reads the mods and the choice again; a mod the choice names that is no longer on the
    /// device leaves the choice.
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

    /// Whether the mod is made for the installed version of the game.
    public func fits(_ item: WorkshopItem) -> Bool {
        guard let build else { return true }
        return item.entry.fits(title, build: build)
    }

    public func kinds(of item: WorkshopItem) -> [WorkshopKind] {
        item.entry.parts.compactMap { services.workshopKinds[$0.kind] }
    }

    /// Whether using the mod sends its files to the build host and prepares the game again.
    public func needsRebuild(_ item: WorkshopItem) -> Bool {
        let platform = services.system.device.device.deviceClass.platform
        return kinds(of: item).contains { $0.effect[platform] == .build }
    }

    /// Adds the mods in a folder or archive the player picked. One added again under its name
    /// replaces the earlier copy, and stays in use if it was.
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

    /// Fetches a mod a friend shared, so it can be used.
    public func subscribe(_ item: WorkshopItem) async {
        fetching.insert(item.entry.id)
        failure = await attempt { try await self.services.workshop.subscribe(item.entry.id) }
        fetching.remove(item.entry.id)
        await reload()
    }

    public func isFetching(_ item: WorkshopItem) -> Bool {
        fetching.contains(item.entry.id)
    }

    /// Whether mods can be sent to friends and one's own devices: the player is online.
    public var canShare: Bool {
        if case .ready = services.burrow { true } else { false }
    }

    /// Sends a mod with its files; returns whether it went.
    public func share(_ item: WorkshopItem, with audience: Audience) async -> Bool {
        isSharing = true
        defer { isSharing = false }
        failure = await attempt { try await self.services.workshop.publish(item.entry.id, to: audience) }
        return failure == nil
    }

    /// Deletes a mod from this device.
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
