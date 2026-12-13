import Foundation
import PotooInterface

/// The library on one device, kept as the person's records in the fake world, so every device
/// of the same person sees the same games and choices.
public actor FakeGameLibrary: GameLibrary {
    private let world: FakeWorld
    private let person: PersonID
    private let hub = EventHub<LibraryChange>()

    public init(world: FakeWorld, person: PersonID) {
        self.world = world
        self.person = person
        let changes = world.changes()
        Task { [hub] in
            for await change in changes {
                guard case .record(person, let kind, let key) = change else { continue }
                switch kind {
                case PlayChoice.descriptor.name: hub.send(.choice(TitleID(key)))
                case LibraryEntry.descriptor.name, CollectionMembership.descriptor.name: hub.send(.items)
                default: break
                }
            }
        }
    }

    public func items() async -> [LibraryItem] {
        let memberships = await world.records(CollectionMembership.self, of: person)
        let choices = await world.records(PlayChoice.self, of: person)
        return await world.records(LibraryEntry.self, of: person).filter { !$0.removed }.map { entry in
            LibraryItem(
                entry: entry,
                collections: Set(memberships.filter { $0.title == entry.title }.map(\.collection)),
                choice: choices.first { $0.title == entry.title }
            )
        }
    }

    public func item(_ title: TitleID) async -> LibraryItem? {
        await items().first { $0.entry.title == title }
    }

    public func add(_ game: HostGame, from host: PersonID) async throws(Reason) {
        try await world.write(LibraryEntry(title: game.title, name: game.name, host: host, added: Date(), cover: game.cover), for: person)
    }

    public func remove(_ title: TitleID) async throws(Reason) {
        guard var entry = await item(title)?.entry else { throw .notFound }
        entry.removed = true
        try await world.write(entry, for: person)
    }

    public func setMember(_ title: TitleID, of collection: String, _ isMember: Bool) async throws(Reason) {
        let membership = CollectionMembership(collection: collection, title: title)
        if isMember {
            try await world.write(membership, for: person)
        } else {
            await world.remove(CollectionMembership.self, key: membership.recordKey, for: person)
        }
    }

    public func choice(for title: TitleID) async -> PlayChoice? {
        await world.records(PlayChoice.self, of: person).first { $0.title == title }
    }

    public func choose(_ choice: PlayChoice) async throws(Reason) {
        guard await item(choice.title) != nil else { throw .notFound }
        try await world.write(choice, for: person)
    }

    public nonisolated func changes() -> AsyncStream<LibraryChange> {
        hub.subscribe()
    }
}
