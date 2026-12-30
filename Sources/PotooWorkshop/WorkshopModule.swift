import BurrowCore
import Foundation
import PotooInterface

public actor WorkshopModule: Workshop {
    public let folder: URL
    let scratch: URL
    private let layouts: ByPlatform<any ModLayout>
    private let kinds: Registry<WorkshopKind>
    private let platform: Platform
    var sharing: Sharing?
    var shared: [WorkshopEntryID: SharedMod] = [:]
    private var library: (any DeviceGames)?
    private var capabilities: (@Sendable (TitleID) async -> Set<Capability>?)?
    private var version: (@Sendable (TitleID) async -> String?)?
    let hub = EventHub<WorkshopChange>()
    let settling: Duration
    let trash: @Sendable (URL) throws -> Void
    var looking: Task<Void, Never>?
    var settled: Set<String>?
    var refused: [String: Refused] = [:]
    /// The mods that lay in the folder when it was last looked at, by game and name, so one whose
    /// folder is replaced by hand stays the mod it was.
    var names: [String: ModIdentity]

    /// `settling` is how long files put into the folder by hand must lie still to count as copied
    /// whole; `trash` takes what they came in once they are added.
    public init(
        folder: URL, scratch: URL, layouts: ByPlatform<any ModLayout>, kinds: Registry<WorkshopKind>, platform: Platform,
        settling: Duration = .seconds(2), trash: @escaping @Sendable (URL) throws -> Void = WorkshopModule.moveToTrash
    ) {
        self.folder = folder
        self.scratch = scratch
        self.layouts = layouts
        self.kinds = kinds
        self.platform = platform
        self.settling = settling
        self.trash = trash
        names = (try? JSONDecoder().decode([String: ModIdentity].self, from: Data(contentsOf: folder.appendingPathComponent(Self.namesFile)))) ?? [:]
    }

    public func use(_ library: any DeviceGames, version: @escaping @Sendable (TitleID) async -> String? = { _ in nil }, capabilities: @escaping @Sendable (TitleID) async -> Set<Capability>?) {
        self.library = library
        self.version = version
        self.capabilities = capabilities
    }

    public nonisolated func folder(of title: TitleID) -> URL {
        folder.appendingPathComponent(title.rawValue, isDirectory: true)
    }

    func layout(of title: TitleID) -> any ModLayout {
        layouts[title] ?? NoMods()
    }

    public func items(for title: TitleID?) async -> [WorkshopItem] {
        var items: [WorkshopItem] = []
        let stored = mods(of: title)
        let conflicts = Self.conflicts(among: stored)
        for mod in stored {
            items.append(WorkshopItem(entry: mod.entry, onDevice: true, problem: await problem(of: mod), conflicts: conflicts[mod.identity.id] ?? []))
        }
        let here = Dictionary(stored.map { ($0.identity.id, $0.entry.parts) }) { first, _ in first }
        let offered = shared.values.map(\.entry).filter { entry in
            here[entry.id] != entry.parts && (title == nil || entry.games.contains(title!))
        }
        items += refused.values.filter { $0.isShown && !$0.isFolder && (title == nil || $0.title == title) }.sorted { $0.file.path < $1.file.path }.map(\.item)
        return items + offered.sorted { $0.published > $1.published }.map { WorkshopItem(entry: $0, onDevice: false) }
    }

    public func add(from source: URL, to title: TitleID) async throws(Reason) -> [WorkshopEntry] {
        let opened = try ModSource(source, scratch: scratch)
        defer { opened.discard() }
        let found = layout(of: title).mods(in: opened.folder)
        try check(found, for: title)
        var entries: [WorkshopEntry] = []
        for mod in found {
            entries.append(try place(mod, of: title).entry)
        }
        hub.send(.items)
        return entries
    }

    public func remove(_ entry: WorkshopEntryID) async throws(Reason) {
        let file = refused.values.first { $0.id == entry }?.file
        guard let place = file ?? mods(of: nil).first(where: { $0.identity.id == entry })?.folder else { throw Reason.unknownMod.with(["entry": entry.rawValue]) }
        do {
            try FileManager.default.removeItem(at: place)
        } catch {
            throw Reason(error)
        }
        refused[place.path] = nil
        hub.send(.items)
    }

    public func modSet(_ ids: [WorkshopEntryID], for title: TitleID, build: GameBuildID) async throws(Reason) -> [ModSelection] {
        let stored = mods(of: title)
        var chosen: [StoredMod] = []
        for id in ids {
            guard let mod = stored.first(where: { $0.identity.id == id }) else { throw Reason.unknownMod.with(["entry": id.rawValue]) }
            if let problem = await problem(of: mod) { throw problem }
            guard mod.entry.fits(title, build: build) else { throw Reason.modDoesNotFit.with(["entry": id.rawValue, "mod": mod.name]) }
            for other in chosen {
                if let path = Self.sharedFile(mod, other) {
                    throw Reason.modConflict.with(["entry": id.rawValue, "mod": mod.name, "with": other.name, "file": path])
                }
            }
            chosen.append(mod)
        }
        return chosen.flatMap(\.entry.selections)
    }

    public func files(of selection: ModSelection) async throws(Reason) -> [URL] {
        guard let mod = mods(of: nil).first(where: { $0.identity.id == selection.entry }),
              let index = mod.contents.parts.firstIndex(where: { $0.kind == selection.kind }),
              mod.identity.files[index] == selection.files
        else { throw Reason.modNotDownloaded.with(["entry": selection.entry.rawValue]) }
        return mod.contents.parts[index].locations
    }

    public func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay] {
        guard let choice = await library?.choice(for: title), !choice.mods.isEmpty else { return [] }
        let stored = mods(of: title)
        let installed = await version?(title)
        return choice.mods.flatMap { selection -> [LaunchOverlay] in
            guard let role = kinds[selection.kind]?.effect[platform].launchRole,
                  let mod = stored.first(where: { $0.identity.id == selection.entry }), mod.entry.fits(title, build: build),
                  Self.isMade(mod, for: installed),
                  let part = mod.contents.parts.first(where: { $0.kind == selection.kind })
            else { return [] }
            return part.locations.map { LaunchOverlay(entry: selection.entry, role: role, location: $0, needs: mod.contents.needs) }
        }
    }

    public nonisolated func changes() -> AsyncStream<WorkshopChange> {
        hub.subscribe()
    }

    func mods(of title: TitleID?) -> [StoredMod] {
        (title.map { [$0] } ?? titles).flatMap { title in
            let folders = Self.folders(in: folder(of: title))
            let named = Set(folders.compactMap { ModIdentity.read(in: $0)?.id })
            return folders.compactMap { folder in
                let earlier = names[Self.key(folder)].flatMap { named.contains($0.id) ? nil : $0 }
                return try? StoredMod.read(folder, of: title, layout: layout(of: title), replacing: earlier)
            }
        }
    }

    var titles: [TitleID] { Self.folders(in: folder).map { TitleID($0.lastPathComponent) } }

    func check(_ found: [FoundMod], for title: TitleID) throws(Reason) {
        guard !found.isEmpty else { throw layout(of: title).nothingFound }
        if let other = found.first(where: { $0.title != nil && $0.title != title }) {
            throw Reason.modForAnotherGame.with(["mod": other.name])
        }
    }

    private func problem(of mod: StoredMod) async -> Reason? {
        guard !mod.contents.parts.isEmpty else { return refused[mod.folder.path]?.problem ?? layout(of: mod.title).nothingFound }
        let able = await capabilities?(mod.title)
        for part in mod.contents.parts {
            guard let kind = kinds[part.kind] else { return Reason.unknownWorkshopKind.with(["kind": part.kind.rawValue]) }
            if let able, !kind.needs.isSubset(of: able) {
                return Reason.modPartUnsupported.with(["kind": part.kind.rawValue, "mod": mod.name])
            }
        }
        guard Self.isMade(mod, for: await version?(mod.title)) else {
            return Reason.modDoesNotFit.with(["entry": mod.identity.id.rawValue, "mod": mod.name])
        }
        return nil
    }

    private static func isMade(_ mod: StoredMod, for version: String?) -> Bool {
        guard let version, !mod.contents.versions.isEmpty else { return true }
        return mod.contents.versions.contains(version)
    }

    func place(_ found: FoundMod, of title: TitleID, as shared: WorkshopEntry? = nil) throws(Reason) -> StoredMod {
        let games = folder(of: title)
        let earlier = shared.flatMap { entry in mods(of: title).first { $0.identity.id == entry.id } }
        let name = (earlier?.name ?? found.name).replacingOccurrences(of: "/", with: "-")
        let destination = games.appendingPathComponent(name, isDirectory: true)
        let incoming = games.appendingPathComponent(".incoming-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: games, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: found.folder, to: incoming)
            try? FileManager.default.removeItem(at: incoming.appendingPathComponent(ModIdentity.fileName))
            let kept = ModIdentity.read(in: destination)
            if let shared {
                guard kept == nil || kept?.id == shared.id else { throw Reason.modNameTaken.with(["mod": name]) }
                try ModIdentity(id: shared.id, added: kept?.added ?? Date(), author: shared.author).write(in: incoming)
            } else if let kept {
                try ModIdentity(id: kept.id, added: kept.added, author: kept.author).write(in: incoming)
            }
            if let shared, try StoredMod.read(incoming, of: title, layout: layout(of: title)).entry.parts != shared.parts {
                throw Reason.damagedFile.with(["entry": shared.id.rawValue])
            }
            try FolderSwap.put(incoming, at: destination)
        } catch {
            try? FileManager.default.removeItem(at: incoming)
            throw Reason(error)
        }
        return try StoredMod.read(destination, of: title, layout: layout(of: title))
    }

    private static func sharedFile(_ one: StoredMod, _ other: StoredMod) -> String? {
        one.replaces.intersection(other.replaces).min()
    }

    private static func conflicts(among mods: [StoredMod]) -> [WorkshopEntryID: Set<WorkshopEntryID>] {
        var found: [WorkshopEntryID: Set<WorkshopEntryID>] = [:]
        for sameGame in Dictionary(grouping: mods, by: \.title).values {
            var owners: [String: [WorkshopEntryID]] = [:]
            for mod in sameGame {
                for path in mod.replaces { owners[path, default: []].append(mod.identity.id) }
            }
            for sharing in Set(owners.values) where sharing.count > 1 {
                for id in sharing { found[id, default: []].formUnion(sharing.filter { $0 != id }) }
            }
        }
        return found
    }

    private static func folders(in folder: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}
