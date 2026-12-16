import Foundation
import PotooInterface

/// The mods on this device. The store is the folder itself: one folder per game, one per mod
/// inside it, in the layout the game's engine reads, so a mod put there by hand counts as much
/// as one added through the app. Which mods a game uses is the library's play choice.
public actor WorkshopModule: Workshop {
    private let folder: URL
    private let scratch: URL
    private let layout: any ModLayout
    private let kinds: Registry<WorkshopKind>
    private let platform: Platform
    private var library: (any GameLibrary)?
    private var capabilities: (@Sendable (TitleID) async -> Set<Capability>?)?
    private let hub = EventHub<WorkshopChange>()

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
        for mod in mods(of: title) {
            items.append(WorkshopItem(entry: mod.entry, subscribed: true, ready: true, problem: await problem(of: mod)))
        }
        return items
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
            entries.append(try place(mod, in: folder(of: title), of: title).entry)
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

    public func publish(_ entry: WorkshopEntry, files: [URL], to audience: Audience) async throws(Reason) -> WorkshopEntry { throw .unsupported }
    public func withdraw(_ entry: WorkshopEntryID) async throws(Reason) { throw .unsupported }
    public func subscribe(_ entry: WorkshopEntryID) async throws(Reason) { throw .unsupported }
    public func unsubscribe(_ entry: WorkshopEntryID) async throws(Reason) { throw .unsupported }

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

    private func mods(of title: TitleID?) -> [StoredMod] {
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
    /// id, so a newer copy of a mod stays the mod the game uses.
    private func place(_ found: FoundMod, in games: URL, of title: TitleID) throws(Reason) -> StoredMod {
        let name = found.name.replacingOccurrences(of: "/", with: "-")
        let destination = games.appendingPathComponent(name, isDirectory: true)
        let incoming = games.appendingPathComponent(".incoming-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: games, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: found.folder, to: incoming)
            if let kept = ModIdentity.read(in: destination) {
                try ModIdentity(id: kept.id, added: kept.added).write(in: incoming)
                try FileManager.default.removeItem(at: destination)
            } else {
                try? FileManager.default.removeItem(at: incoming.appendingPathComponent(ModIdentity.fileName))
            }
            try FileManager.default.moveItem(at: incoming, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: incoming)
            throw Reason(error)
        }
        return try StoredMod.read(destination, of: title, layout: layout)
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
