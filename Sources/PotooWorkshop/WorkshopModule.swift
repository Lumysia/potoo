import BurrowCore
import Foundation
import PotooInterface

/// The mods on this device. The store is the folder itself: one folder per game, one per mod
/// inside it, in the layout the game's engine reads, so a mod put there by hand counts as much
/// as one added through the app. Which mods a game uses is the library's play choice.
public actor WorkshopModule: Workshop {
    private let folder: URL
    let scratch: URL
    let layout: any ModLayout
    private let kinds: Registry<WorkshopKind>
    private let platform: Platform
    var sharing: Sharing?
    var shared: [WorkshopEntryID: SharedMod] = [:]
    private var library: (any GameLibrary)?
    private var capabilities: (@Sendable (TitleID) async -> Set<Capability>?)?
    let hub = EventHub<WorkshopChange>()

    public init(folder: URL, scratch: URL, layout: any ModLayout, kinds: Registry<WorkshopKind>, platform: Platform) {
        self.folder = folder
        self.scratch = scratch
        self.layout = layout
        self.kinds = kinds
        self.platform = platform
    }

    /// The library whose play choices decide the launch overlays, and what each game's installed
    /// build can do, nil while the game isn't installed.
    public func use(_ library: any GameLibrary, capabilities: @escaping @Sendable (TitleID) async -> Set<Capability>?) {
        self.library = library
        self.capabilities = capabilities
    }

    /// Where a game's mods lie, for showing the folder to the player.
    public nonisolated func folder(of title: TitleID) -> URL {
        folder.appendingPathComponent(title.rawValue, isDirectory: true)
    }

    public func items(for title: TitleID?) async -> [WorkshopItem] {
        var items: [WorkshopItem] = []
        let stored = mods(of: title)
        for mod in stored {
            items.append(WorkshopItem(entry: mod.entry, onDevice: true, problem: await problem(of: mod)))
        }
        let here = Dictionary(stored.map { ($0.identity.id, $0.entry.parts) }) { first, _ in first }
        let offered = shared.values.map(\.entry).filter { entry in
            here[entry.id] != entry.parts && (title == nil || entry.games.contains(title!))
        }
        return items + offered.sorted { $0.published > $1.published }.map { WorkshopItem(entry: $0, onDevice: false) }
    }

    public func add(from source: URL, to title: TitleID) async throws(Reason) -> [WorkshopEntry] {
        let opened = try ModSource(source, scratch: scratch)
        defer { opened.discard() }
        let found = layout.mods(in: opened.folder)
        guard !found.isEmpty else { throw Reason.noModFound }
        if let other = found.first(where: { $0.title != nil && $0.title?.rawValue.lowercased() != title.rawValue.lowercased() }) {
            throw Reason.modForAnotherGame.with(["mod": other.name])
        }
        var entries: [WorkshopEntry] = []
        for mod in found {
            entries.append(try place(mod, of: title).entry)
        }
        hub.send(.items)
        return entries
    }

    public func remove(_ entry: WorkshopEntryID) async throws(Reason) {
        guard let mod = mods(of: nil).first(where: { $0.identity.id == entry }) else { throw Reason.unknownMod.with(["entry": entry.rawValue]) }
        do {
            try FileManager.default.removeItem(at: mod.folder)
        } catch {
            throw Reason(error)
        }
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
        return choice.mods.flatMap { selection -> [LaunchOverlay] in
            guard case .overlay(let role) = kinds[selection.kind]?.effect[platform],
                  let mod = stored.first(where: { $0.identity.id == selection.entry }), mod.entry.fits(title, build: build),
                  let part = mod.contents.parts.first(where: { $0.kind == selection.kind })
            else { return [] }
            return part.locations.map { LaunchOverlay(entry: selection.entry, role: role, location: $0) }
        }
    }

    public nonisolated func changes() -> AsyncStream<WorkshopChange> {
        hub.subscribe()
    }

    func mods(of title: TitleID?) -> [StoredMod] {
        let titles = title.map { [$0] } ?? Self.folders(in: folder).map { TitleID($0.lastPathComponent) }
        return titles.flatMap { title in
            Self.folders(in: folder(of: title)).compactMap { try? StoredMod.read($0, of: title, layout: layout) }
        }
    }

    /// Why a mod can't be used on this device at all: a part of a kind nobody registered, or one
    /// the game's installed build can't take.
    private func problem(of mod: StoredMod) async -> Reason? {
        guard !mod.contents.parts.isEmpty else { return Reason.noModFound }
        let able = await capabilities?(mod.title)
        for part in mod.contents.parts {
            guard let kind = kinds[part.kind] else { return Reason.unknownWorkshopKind.with(["kind": part.kind.rawValue]) }
            if let able, !kind.needs.isSubset(of: able) {
                return Reason.modPartUnsupported.with(["kind": part.kind.rawValue, "mod": mod.name])
            }
        }
        return nil
    }

    /// Copies a found mod into a game's folder. One of the same name is replaced and keeps its
    /// id, so a newer copy of a mod stays the mod the game uses; a mod a friend shared arrives
    /// with the id it has everywhere and replaces the copy of that id once its files are the ones
    /// the friend's entry names.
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
            if let shared, try StoredMod.read(incoming, of: title, layout: layout).entry.parts != shared.parts {
                throw Reason.damagedFile.with(["entry": shared.id.rawValue])
            }
            try Self.swap(incoming, into: destination)
        } catch {
            try? FileManager.default.removeItem(at: incoming)
            throw Reason(error)
        }
        return try StoredMod.read(destination, of: title, layout: layout)
    }

    private static func swap(_ new: URL, into place: URL) throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: place.path) else { return try manager.moveItem(at: new, to: place) }
        let old = place.deletingLastPathComponent().appendingPathComponent(".replaced-\(UUID().uuidString)", isDirectory: true)
        try manager.moveItem(at: place, to: old)
        do {
            try manager.moveItem(at: new, to: place)
        } catch {
            try manager.moveItem(at: old, to: place)
            throw error
        }
        try? manager.removeItem(at: old)
    }

    private static func sharedFile(_ one: StoredMod, _ other: StoredMod) -> String? {
        let mine = one.contents.parts.reduce(into: Set<String>()) { $0.formUnion($1.replaces) }
        let theirs = other.contents.parts.reduce(into: Set<String>()) { $0.formUnion($1.replaces) }
        return mine.intersection(theirs).min()
    }

    private static func folders(in folder: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}
