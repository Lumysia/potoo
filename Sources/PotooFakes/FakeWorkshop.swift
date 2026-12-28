import Foundation
import PotooInterface

public actor FakeWorkshop: Workshop {
    private let world: FakeWorld
    private let person: PersonRef
    private let platform: Platform
    private let kinds: Registry<WorkshopKind>
    private let storage: any AppStorage
    private var library: (any GameLibrary)?
    private var onDevice: [WorkshopEntryID: WorkshopEntry] = [:]
    private let hub = EventHub<WorkshopChange>()

    private static let patchExtensions: Set<String> = ["ips", "pchtxt"]

    public init(world: FakeWorld, person: PersonRef, platform: Platform, kinds: Registry<WorkshopKind>, storage: any AppStorage) {
        self.world = world
        self.person = person
        self.platform = platform
        self.kinds = kinds
        self.storage = storage
    }

    public func use(_ library: any GameLibrary) {
        self.library = library
    }

    public func items(for title: TitleID?) async -> [WorkshopItem] {
        let shared = await sharedEntries().filter { onDevice[$0.id] != $0 }
        let all = onDevice.values.map { WorkshopItem(entry: $0, onDevice: true, conflicts: conflicts(of: $0)) } + shared.map { WorkshopItem(entry: $0, onDevice: false) }
        return all.filter { title == nil || $0.entry.games.contains(title!) }.sorted { $0.entry.id < $1.entry.id }
    }

    public nonisolated func folder(of title: TitleID) -> URL {
        storage.folder(.media).deletingLastPathComponent().appendingPathComponent("workshop/\(title.rawValue)")
    }

    public func add(from source: URL, to title: TitleID) async throws(Reason) -> [WorkshopEntry] {
        guard let data = FileManager.default.contents(atPath: source.path) else { throw .noModFound }
        let kind: WorkshopKindID = Self.patchExtensions.contains(source.pathExtension.lowercased()) ? .codePatch : .resourceMod
        let digest = await world.put(data)
        let entry = WorkshopEntry(parts: [WorkshopPart(kind: kind, files: [digest])], name: LocalizedText(["en": source.deletingPathExtension().lastPathComponent]), games: [title], published: Date())
        try keep(data, as: digest)
        onDevice[entry.id] = entry
        hub.send(.items)
        return [entry]
    }

    public func remove(_ id: WorkshopEntryID) async throws(Reason) {
        guard let entry = onDevice.removeValue(forKey: id) else { throw .unknownMod }
        let inUse = Set(onDevice.values.flatMap { $0.parts.flatMap(\.files) })
        for digest in entry.parts.flatMap(\.files) where !inUse.contains(digest) {
            try? FileManager.default.removeItem(at: location(of: digest))
        }
        hub.send(.items)
    }

    public func publish(_ id: WorkshopEntryID, to audience: Audience) async throws(Reason) {
        guard case .people(let people) = audience else { throw .unsupported }
        guard var entry = onDevice[id] else { throw .unknownMod }
        entry.author = person
        onDevice[id] = entry
        _ = try await world.send(entry, from: person, to: people)
        hub.send(.item(id))
    }

    public func subscribe(_ id: WorkshopEntryID) async throws(Reason) {
        guard let entry = await sharedEntries().first(where: { $0.id == id }) else { throw .unknownMod }
        for digest in entry.parts.flatMap(\.files) {
            guard let data = await world.file(digest), FakeDigest.of(data) == digest else { throw .damagedFile }
            try keep(data, as: digest)
        }
        onDevice[id] = entry
        hub.send(.item(id))
    }

    public func modSet(_ ids: [WorkshopEntryID], for title: TitleID, build: GameBuildID) async throws(Reason) -> [ModSelection] {
        var selections: [ModSelection] = []
        for id in ids {
            guard let entry = onDevice[id] else { throw Reason.unknownMod.with(["entry": id.rawValue]) }
            guard entry.fits(title, build: build) else { throw Reason.modDoesNotFit.with(["entry": id.rawValue]) }
            if let other = ids.prefix(while: { $0 != id }).first(where: conflicts(of: entry).contains) {
                throw Reason.modConflict.with(["entry": id.rawValue, "with": other.rawValue])
            }
            selections += entry.selections
        }
        return selections
    }

    public func files(of selection: ModSelection) async throws(Reason) -> [URL] {
        let urls = selection.files.map(location(of:))
        guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { throw .modNotDownloaded }
        return urls
    }

    public func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay] {
        guard let choice = await library?.choice(for: title) else { return [] }
        return choice.mods.flatMap { mod -> [LaunchOverlay] in
            guard case .overlay(let role) = kinds[mod.kind]?.effect[platform] else { return [] }
            return mod.files.map { LaunchOverlay(entry: mod.entry, role: role, location: location(of: $0)) }
        }
    }

    public func look() {}

    public nonisolated func changes() -> AsyncStream<WorkshopChange> {
        hub.subscribe()
    }

    private func conflicts(of entry: WorkshopEntry) -> Set<WorkshopEntryID> {
        Set(onDevice.values.filter { other in
            other.id != entry.id && other.name == entry.name && !Set(other.games).isDisjoint(with: entry.games)
                && other.parts.contains { $0.kind == .resourceMod } && entry.parts.contains { $0.kind == .resourceMod }
        }.map(\.id))
    }

    private func sharedEntries() async -> [WorkshopEntry] {
        var latest: [WorkshopEntryID: WorkshopEntry] = [:]
        for message in await world.messages(WorkshopEntry.self, for: person) where message.content.author == message.from && message.from != person {
            latest[message.content.id] = message.content
        }
        return Array(latest.values)
    }

    private func keep(_ data: Data, as digest: Digest) throws(Reason) {
        let url = location(of: digest)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        } catch {
            throw Reason(error)
        }
    }

    private func location(of digest: Digest) -> URL {
        storage.folder(.media).deletingLastPathComponent().appendingPathComponent("workshop/\(digest.rawValue)")
    }
}
