import Foundation
import PotooInterface

/// The workshop on one device: entries arrive as messages, files are placed in and fetched from
/// the fake world, and the library's play choice decides which overlays a launch gets.
public actor FakeWorkshop: Workshop {
    private let world: FakeWorld
    private let person: PersonID
    private let platform: Platform
    private let kinds: Registry<WorkshopKind>
    private let storage: any AppStorage
    private var library: (any GameLibrary)?
    private var published: [WorkshopEntryID: (entry: WorkshopEntry, audience: [PersonID], messages: [String])] = [:]
    private var added: [WorkshopEntryID: WorkshopEntry] = [:]
    private let hub = EventHub<WorkshopChange>()

    public init(world: FakeWorld, person: PersonID, platform: Platform, kinds: Registry<WorkshopKind>, storage: any AppStorage) {
        self.world = world
        self.person = person
        self.platform = platform
        self.kinds = kinds
        self.storage = storage
    }

    /// The library whose play choices decide the launch overlays.
    public func use(_ library: any GameLibrary) {
        self.library = library
    }

    public func items(for title: TitleID?) async -> [WorkshopItem] {
        let subscriptions = Set(await world.records(WorkshopSubscription.self, of: person).map(\.entry)).union(added.keys)
        return await latestEntries().filter { title == nil || $0.games.contains(title!) }.map { entry in
            WorkshopItem(entry: entry, subscribed: subscriptions.contains(entry.id), ready: isReady(entry), problem: entry.withdrawn ? Reason.modWithdrawn : nil)
        }
    }

    public nonisolated func folder(of title: TitleID) -> URL {
        storage.folder(.media).deletingLastPathComponent().appendingPathComponent("workshop/\(title.rawValue)")
    }

    public func add(from source: URL, to title: TitleID) async throws(Reason) -> [WorkshopEntry] {
        guard let data = FileManager.default.contents(atPath: source.path) else { throw .noModFound }
        let digest = await world.put(data)
        let entry = WorkshopEntry(parts: [WorkshopPart(kind: .resourceMod, files: [digest])], name: LocalizedText(["en": source.deletingPathExtension().lastPathComponent]), games: [title], published: Date())
        do {
            try FileManager.default.createDirectory(at: location(of: digest).deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: location(of: digest))
        } catch {
            throw Reason(error)
        }
        added[entry.id] = entry
        hub.send(.items)
        return [entry]
    }

    public func remove(_ id: WorkshopEntryID) async throws(Reason) {
        guard let entry = added.removeValue(forKey: id) else { throw .unknownMod }
        for digest in entry.parts.flatMap(\.files) {
            try? FileManager.default.removeItem(at: location(of: digest))
        }
        hub.send(.items)
    }

    public func publish(_ entry: WorkshopEntry, files: [URL], to audience: Audience) async throws(Reason) -> WorkshopEntry {
        guard case .people(let people) = audience else { throw .unsupported }
        guard entry.parts.count == 1, kinds[entry.parts[0].kind] != nil else { throw .unknownWorkshopKind }
        var entry = entry
        entry.author = person
        entry.parts[0].files = []
        for url in files {
            guard let data = FileManager.default.contents(atPath: url.path) else { throw .notFound }
            entry.parts[0].files.append(await world.put(data))
        }
        let id = try await world.send(entry, from: person, to: people + [person])
        published[entry.id] = (entry, people, [id])
        hub.send(.item(entry.id))
        return entry
    }

    public func withdraw(_ id: WorkshopEntryID) async throws(Reason) {
        guard var record = published[id] else { throw .notFound }
        record.entry.withdrawn = true
        record.entry.version += 1
        record.messages.append(try await world.send(record.entry, from: person, to: record.audience + [person]))
        published[id] = record
        hub.send(.item(id))
    }

    public func subscribe(_ id: WorkshopEntryID) async throws(Reason) {
        guard let entry = await latestEntries().first(where: { $0.id == id }), !entry.withdrawn else { throw .notFound }
        try await world.write(WorkshopSubscription(entry: id), for: person)
        for digest in entry.parts.flatMap(\.files) {
            guard let data = await world.file(digest), FakeDigest.of(data) == digest else { throw .damagedFile }
            let url = location(of: digest)
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url)
            } catch {
                throw Reason(error)
            }
        }
        hub.send(.item(id))
    }

    public func unsubscribe(_ id: WorkshopEntryID) async throws(Reason) {
        await world.remove(WorkshopSubscription.self, key: id.rawValue, for: person)
        let inUse = Set(await (library?.items() ?? []).flatMap { $0.choice?.mods ?? [] }.flatMap(\.files))
        for digest in await latestEntries().first(where: { $0.id == id })?.parts.flatMap(\.files) ?? [] where !inUse.contains(digest) {
            try? FileManager.default.removeItem(at: location(of: digest))
        }
        hub.send(.item(id))
    }

    public func modSet(_ ids: [WorkshopEntryID], for title: TitleID, build: GameBuildID) async throws(Reason) -> [ModSelection] {
        let entries = await latestEntries()
        var placed: Set<WorkshopEntryID> = []
        var selections: [ModSelection] = []
        for id in ids {
            guard let entry = entries.first(where: { $0.id == id }), !entry.withdrawn else { throw Reason.unknownMod.with(["entry": id.rawValue]) }
            guard entry.fits(title, build: build) else { throw Reason.modDoesNotFit.with(["entry": id.rawValue]) }
            guard isReady(entry) else { throw Reason.modNotDownloaded.with(["entry": id.rawValue]) }
            if let missing = entry.dependencies.first(where: { !placed.contains($0) }) {
                throw (ids.contains(missing) ? Reason.modDependencyOrder : Reason.modMissingDependency).with(["entry": id.rawValue, "needs": missing.rawValue])
            }
            placed.insert(id)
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

    public nonisolated func changes() -> AsyncStream<WorkshopChange> {
        hub.subscribe()
    }

    private func latestEntries() async -> [WorkshopEntry] {
        var latest: [WorkshopEntryID: WorkshopEntry] = [:]
        for message in await world.messages(WorkshopEntry.self, for: person) where (latest[message.content.id]?.version ?? 0) < message.content.version {
            guard message.content.author == message.from else { continue }
            latest[message.content.id] = message.content
        }
        return (Array(latest.values) + added.values).sorted { $0.id < $1.id }
    }

    private func isReady(_ entry: WorkshopEntry) -> Bool {
        entry.parts.flatMap(\.files).allSatisfy { FileManager.default.fileExists(atPath: location(of: $0).path) }
    }

    private func location(of digest: Digest) -> URL {
        storage.folder(.media).deletingLastPathComponent().appendingPathComponent("workshop/\(digest.rawValue)")
    }
}
