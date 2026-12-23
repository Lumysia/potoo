import Foundation
import PotooInterface

public actor FakeGameLibrary: GameLibrary {
    private let world: FakeWorld
    private let person: PersonRef
    private let hub = EventHub<LibraryChange>()
    private var entries: [TitleID: LibraryEntry] = [:]
    private var choices: [TitleID: PlayChoice] = [:]

    public init(world: FakeWorld, person: PersonRef) {
        self.world = world
        self.person = person
        let changes = world.changes()
        Task { [hub] in
            for await change in changes {
                guard case .record(person, CollectionMembership.descriptor.name, _) = change else { continue }
                hub.send(.items)
            }
        }
    }

    public func items() async -> [LibraryItem] {
        let memberships = await world.records(CollectionMembership.self, of: person)
        return entries.values.sorted { $0.title.rawValue < $1.title.rawValue }.map { entry in
            LibraryItem(
                entry: entry,
                collections: Set(memberships.filter { $0.title == entry.title }.map(\.collection)),
                choice: choices[entry.title]
            )
        }
    }

    public func item(_ title: TitleID) async -> LibraryItem? {
        await items().first { $0.entry.title == title }
    }

    public func add(_ game: HostGame, from host: PersonRef) async throws(Reason) {
        entries[game.title] = LibraryEntry(title: game.title, name: game.name, host: host, added: Date())
        hub.send(.items)
    }

    public func update(from games: [HostGame], on host: PersonRef) async throws(Reason) {
        var changed = false
        for game in games {
            guard var entry = entries[game.title], entry.host == host, entry.name != game.name else { continue }
            entry.name = game.name
            entries[game.title] = entry
            changed = true
        }
        if changed { hub.send(.items) }
    }

    public func remove(_ title: TitleID) async throws(Reason) {
        guard entries.removeValue(forKey: title) != nil else { throw .notFound }
        choices[title] = nil
        hub.send(.items)
    }

    public func setMember(_ title: TitleID, of collection: String, _ isMember: Bool) async throws(Reason) {
        guard entries[title] != nil else { throw .notFound }
        let membership = CollectionMembership(collection: collection, title: title)
        if isMember {
            try await world.write(membership, for: person)
        } else {
            await world.remove(CollectionMembership.self, key: membership.recordKey, for: person)
        }
    }

    public func choice(for title: TitleID) async -> PlayChoice? {
        choices[title]
    }

    public func choose(_ choice: PlayChoice) async throws(Reason) {
        guard entries[choice.title] != nil else { throw .notFound }
        choices[choice.title] = choice
        hub.send(.choice(choice.title))
    }

    public nonisolated func changes() -> AsyncStream<LibraryChange> {
        hub.subscribe()
    }
}
