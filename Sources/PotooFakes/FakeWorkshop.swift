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
        let subscriptions = Set(await world.records(WorkshopSubscription.self, of: person).map(\.entry))
        return await latestEntries().filter { title == nil || $0.games.contains(title!) }.map { entry in
            WorkshopItem(entry: entry, subscribed: subscriptions.contains(entry.id), ready: isReady(entry), problem: entry.withdrawn ? Reason("withdrawn") : nil)
        }
    }

    public func publish(_ entry: WorkshopEntry, files: [URL], to audience: Audience) async throws(Reason) -> WorkshopEntry {
        guard case .people(let people) = audience else { throw .unsupported }
        guard kinds[entry.kind] != nil else { throw Reason("unknown-workshop-kind") }
        var entry = entry
        entry.author = person
        entry.files = []
        for url in files {
            guard let data = FileManager.default.contents(atPath: url.path) else { throw .notFound }
            entry.files.append(await world.put(data))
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
        for digest in entry.files {
            guard let data = await world.file(digest), FakeDigest.of(data) == digest else { throw Reason("damaged-file") }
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
        for digest in await latestEntries().first(where: { $0.id == id })?.files ?? [] where !inUse.contains(digest) {
            try? FileManager.default.removeItem(at: location(of: digest))
        }
        hub.send(.item(id))
    }

    public func modSet(_ ids: [WorkshopEntryID], for title: TitleID, build: GameBuildID) async throws(Reason) -> [ModSelection] {
        let entries = await latestEntries()
        var placed: Set<WorkshopEntryID> = []
        var selections: [ModSelection] = []
        for id in ids {
            guard let entry = entries.first(where: { $0.id == id }), !entry.withdrawn else { throw Reason("unknown-mod", ["entry": id.rawValue]) }
            guard entry.fits(title, build: build) else { throw Reason("mod-does-not-fit", ["entry": id.rawValue]) }
            guard isReady(entry) else { throw Reason("mod-not-downloaded", ["entry": id.rawValue]) }
            if let missing = entry.dependencies.first(where: { !placed.contains($0) }) {
                throw Reason(ids.contains(missing) ? "dependency-order" : "missing-dependency", ["entry": id.rawValue, "needs": missing.rawValue])
            }
            placed.insert(id)
            selections.append(ModSelection(entry: id, version: entry.version, kind: entry.kind, files: entry.files))
        }
        return selections
    }

    public func files(of selection: ModSelection) async throws(Reason) -> [URL] {
        let urls = selection.files.map(location(of:))
        guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { throw Reason("mod-not-downloaded") }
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
        return latest.values.sorted { $0.id < $1.id }
    }

    private func isReady(_ entry: WorkshopEntry) -> Bool {
        entry.files.allSatisfy { FileManager.default.fileExists(atPath: location(of: $0).path) }
    }

    private func location(of digest: Digest) -> URL {
        storage.folder(.media).deletingLastPathComponent().appendingPathComponent("workshop/\(digest.rawValue)")
    }
}
