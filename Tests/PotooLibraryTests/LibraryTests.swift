import struct BurrowCore.AppData
import struct BurrowCore.LatestRecords
import struct BurrowCore.RecordSet
import BurrowFake
import Foundation
import GRDB
import PotooBurrow
import PotooInterface
import PotooLibrary
import Testing

@MainActor
struct LibraryTests {
    let host: PersonID = "host-1"
    let game = HostGame(title: "0100000000010000", name: "Mountain Trail", base: "sha256:base", versions: [HostGame.Version(update: "sha256:v2", number: 131_072, display: "1.2.0")])

    func choice(update: Digest? = "sha256:v2") -> PlayChoice {
        PlayChoice(title: game.title, host: host, base: game.base, update: update, chosen: Date(timeIntervalSince1970: 1_000))
    }

    func burrowData() async throws -> AppData {
        let data = FakeBurrow(.fresh("Tester")).burrow.data
        try await data.register(DataKinds.all)
        return data
    }

    @Test func worksWithoutBurrowAndHandsOverLater() async throws {
        let database = try DatabaseQueue()
        let library = try Library(database: database)
        try await library.add(game, from: host)
        try await library.choose(choice())
        try await library.setMember(game.title, of: CollectionMembership.favorites, true)
        let item = try #require(await library.item(game.title))
        #expect(item.isFavorite)
        #expect(item.choice == choice())

        let data = try await burrowData()
        await library.connect(data)
        try await eventually { try await data.values(in: LatestRecords<String, PlayChoice>(PlayChoice.self))[game.title.rawValue] == choice() }
        #expect(try await data.values(in: LatestRecords<String, LibraryEntry>(LibraryEntry.self))[game.title.rawValue]?.name == game.name)
        #expect(try await data.elements(in: RecordSet<CollectionMembership>(CollectionMembership.self)) == [CollectionMembership(collection: CollectionMembership.favorites, title: game.title)])
        try await eventually { try await database.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM library_outbox") } == 0 }
    }

    @Test func anotherDevicesChoiceArrivesAsAChoiceChange() async throws {
        let library = try Library(database: try DatabaseQueue())
        let data = try await burrowData()
        await library.connect(data)
        try await library.add(game, from: host)
        let changes = library.changes()
        let other = choice(update: nil)
        try await data.set(other, for: game.title.rawValue, in: LatestRecords<String, PlayChoice>(PlayChoice.self))
        try await eventually { await library.choice(for: game.title) == other }
        var iterator = changes.makeAsyncIterator()
        var seen: [LibraryChange] = []
        while let change = await iterator.next() {
            seen.append(change)
            if change == .choice(game.title) { break }
        }
        #expect(seen.contains(.choice(game.title)))
    }

    @Test func pendingLocalWriteIsNotOverwrittenByOlderBurrowState() async throws {
        let database = try DatabaseQueue()
        let library = try Library(database: database)
        try await library.add(game, from: host)
        try await library.choose(choice())
        let data = try await burrowData()
        try await data.set(choice(update: nil), for: game.title.rawValue, in: LatestRecords<String, PlayChoice>(PlayChoice.self))
        await library.connect(data)
        try await eventually { try await database.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM library_outbox") } == 0 }
        try await eventually { await library.choice(for: game.title) == choice() }
        #expect(try await data.values(in: LatestRecords<String, PlayChoice>(PlayChoice.self))[game.title.rawValue] == choice())
    }

    @Test func removedGamesLeaveTheListAndRefuseChoices() async throws {
        let library = try Library(database: try DatabaseQueue())
        try await library.add(game, from: host)
        try await library.remove(game.title)
        #expect(await library.items().isEmpty)
        await #expect(throws: Reason.notFound) { try await library.choose(choice()) }
        await #expect(throws: Reason.notFound) { try await library.remove(game.title) }
    }

    @Test func membershipRemovalSyncs() async throws {
        let library = try Library(database: try DatabaseQueue())
        let data = try await burrowData()
        await library.connect(data)
        try await library.add(game, from: host)
        try await library.setMember(game.title, of: "racing", true)
        try await eventually { try await data.elements(in: RecordSet<CollectionMembership>(CollectionMembership.self)).count == 1 }
        try await data.remove(CollectionMembership(collection: "racing", title: game.title), from: RecordSet<CollectionMembership>(CollectionMembership.self))
        try await eventually { await library.item(game.title)?.collections.isEmpty == true }
    }
}

func eventually(_ condition: () async throws -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while ContinuousClock.now < deadline {
        if try await condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("condition never held", sourceLocation: sourceLocation)
}
