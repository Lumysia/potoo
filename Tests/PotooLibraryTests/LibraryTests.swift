import struct BurrowCore.AppData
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

    @Test func everyPlayerSeesTheDevicesGamesAndKeepsTheirOwnCollections() async throws {
        let device = try DatabaseQueue()
        let first = try Library(device: device, player: try DatabaseQueue())
        try await first.add(game, from: host)
        try await first.choose(choice())
        try await first.setMember(game.title, of: CollectionMembership.favorites, true)

        let second = try Library(device: device, player: try DatabaseQueue())
        let item = try #require(await second.item(game.title))
        #expect(item.choice == choice())
        #expect(!item.isFavorite)
        #expect(await first.item(game.title)?.isFavorite == true)
    }

    @Test func aGameTakesItsHostsNewerNamesAndNoOtherHosts() async throws {
        let library = try Library(device: try DatabaseQueue(), player: try DatabaseQueue())
        try await library.add(game, from: host)
        let added = try #require(await library.item(game.title)).entry.added
        var renamed = game
        renamed.name = LocalizedText(["en-US": "Mountain Trail", "zh-Hans": "山径"])
        try await library.update(from: [renamed], on: "host-2")
        #expect(await library.item(game.title)?.entry.name == "Mountain Trail")
        try await library.update(from: [renamed], on: host)
        let entry = try #require(await library.item(game.title)).entry
        #expect(entry.name == renamed.name)
        #expect(entry.added == added)
    }

    @Test func anEntryStoredWithAPlainNameIsKept() async throws {
        let device = try DatabaseQueue()
        _ = try Library(device: device, player: try DatabaseQueue())
        try await device.write { db in
            try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = 'library.localized-names'")
            try db.execute(sql: "INSERT INTO library_entries (title, payload) VALUES (?, ?)", arguments: [game.title.rawValue, Data(#"{"added":0,"host":"host-1","name":"Mountain Trail","title":"0100000000010000"}"#.utf8)])
        }
        let library = try Library(device: device, player: try DatabaseQueue())
        #expect(await library.item(game.title)?.entry.name == "Mountain Trail")
    }

    @Test func collectionsWorkWithoutBurrowAndAreHandedOverLater() async throws {
        let player = try DatabaseQueue()
        let library = try Library(device: try DatabaseQueue(), player: player)
        try await library.add(game, from: host)
        try await library.setMember(game.title, of: CollectionMembership.favorites, true)

        let data = try await burrowData()
        await library.connect(data)
        try await eventually { try await data.elements(in: RecordSet<CollectionMembership>(CollectionMembership.self)) == [CollectionMembership(collection: CollectionMembership.favorites, title: game.title)] }
        try await eventually { try await player.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM library_outbox") } == 0 }
    }

    @Test func aLibraryThatCantBeReadIsAnErrorAndNotEmpty() async throws {
        let device = try DatabaseQueue()
        let library = try Library(device: device, player: try DatabaseQueue())
        try await library.add(game, from: host)
        try await device.write { db in try db.execute(sql: "ALTER TABLE library_entries RENAME TO moved") }
        await #expect(throws: Reason.self) { try await library.items() }
    }

    @Test func removedGamesLeaveTheListAndRefuseChoices() async throws {
        let library = try Library(device: try DatabaseQueue(), player: try DatabaseQueue())
        try await library.add(game, from: host)
        try await library.choose(choice())
        try await library.remove(game.title)
        #expect(try await library.items().isEmpty)
        #expect(await library.choice(for: game.title) == nil)
        await #expect(throws: Reason.notFound) { try await library.choose(choice()) }
        await #expect(throws: Reason.notFound) { try await library.remove(game.title) }
        await #expect(throws: Reason.notFound) { try await library.setMember(game.title, of: "racing", true) }
    }

    @Test func membershipRemovalSyncs() async throws {
        let library = try Library(device: try DatabaseQueue(), player: try DatabaseQueue())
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
