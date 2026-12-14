import Foundation
import GRDB
import PotooInterface
import PotooPlayers
import Testing

@Suite struct PlayersModuleTests {
    let database = try! DatabaseQueue()

    func module() throws -> PlayersModule {
        try PlayersModule(database: database, firstName: "Player 1")
    }

    @Test func aNewDeviceHasOneLocalPlayerWhoIsActive() async throws {
        let players = try module()
        let all = await players.all()
        #expect(all.map(\.name) == ["Player 1"])
        #expect(all[0].person == nil)
        #expect(await players.active() == all[0])
        #expect(await players.asksAtLaunch() == false)
    }

    @Test func reopeningKeepsPlayersAndTheActiveOne() async throws {
        let first = try module()
        let added = try await first.add(name: "Mira", avatar: PlayerAvatar(animal: "hare", color: "green"))
        try await first.activate(added.id)
        let reopened = try module()
        #expect(await reopened.all().map(\.name) == ["Player 1", "Mira"])
        #expect(await reopened.active().id == added.id)
    }

    @Test func aPhotoStaysWithItsPlayerAndTheAnimalUnderneathComesBack() async throws {
        let players = try module()
        let photo = PlayerPhoto(digest: "p1", size: 100)
        let mira = try await players.add(name: "Mira", avatar: PlayerAvatar(animal: "hare", color: "green", photo: photo))
        #expect(try await reopenedAvatar(of: mira, players).photo == photo)
        try await players.edit(mira.id, name: "Mira", avatar: PlayerAvatar(animal: "hare", color: "green"))
        let removed = try await reopenedAvatar(of: mira, players)
        #expect(removed == PlayerAvatar(animal: "hare", color: "green"))
    }

    private func reopenedAvatar(of player: Player, _ players: PlayersModule) async throws -> PlayerAvatar {
        let found = await players.all().first { $0.id == player.id }
        return try #require(found).avatar
    }

    @Test func aDeviceHoldsAtMostAConsolesWorthOfPlayers() async throws {
        let players = try module()
        for index in 2...Player.limit {
            _ = try await players.add(name: "P\(index)", avatar: PlayerAvatar.next(after: await players.all().map(\.avatar)))
        }
        await #expect(throws: Reason.tooManyPlayers) { _ = try await players.add(name: "One more", avatar: PlayerAvatar(animal: "ant", color: "red")) }
        #expect(Set(await players.all().map(\.avatar)).count == Player.limit)
    }

    @Test func anIdentityBelongsToOnePlayerOnADevice() async throws {
        let players = try module()
        let first = await players.active()
        let second = try await players.add(name: "Ines", avatar: PlayerAvatar(animal: "cat", color: "pink"))
        try await players.setIdentity("person-a", of: first.id)
        await #expect(throws: Reason.identityInUse) { try await players.setIdentity("person-a", of: second.id) }
        try await players.setIdentity(nil, of: first.id)
        try await players.setIdentity("person-a", of: second.id)
        #expect(await players.all().map(\.person) == [nil, "person-a"])
    }

    @Test func removingTheActivePlayerActivatesAnotherAndTheLastStays() async throws {
        let players = try module()
        let first = await players.active()
        let second = try await players.add(name: "Ines", avatar: PlayerAvatar(animal: "cat", color: "pink"))
        try await players.activate(second.id)
        let changes = players.changes()
        try await players.remove(second.id)
        var iterator = changes.makeAsyncIterator()
        #expect(await iterator.next() == .active(first.id))
        #expect(await players.active().id == first.id)
        await #expect(throws: Reason.lastPlayer) { try await players.remove(first.id) }
        await #expect(throws: Reason.notFound) { try await players.activate(second.id) }
    }

    @Test func editsAndTheLaunchQuestionAreKept() async throws {
        let players = try module()
        let first = await players.active()
        try await players.edit(first.id, name: "Noor", avatar: PlayerAvatar(animal: "fish", color: "teal"))
        try await players.setAsksAtLaunch(true)
        let reopened = try module()
        #expect(await reopened.active().name == "Noor")
        #expect(await reopened.active().avatar == PlayerAvatar(animal: "fish", color: "teal"))
        #expect(await reopened.asksAtLaunch())
    }

    @Test func namesAreTrimmedAndKeptShortEnoughForGames() async throws {
        let players = try module()
        let added = try await players.add(name: "  Robin  ", avatar: PlayerAvatar(animal: "bird", color: "red"))
        #expect(added.name == "Robin")
        await #expect(throws: Reason.invalidName) { _ = try await players.add(name: "   ", avatar: added.avatar) }
        await #expect(throws: Reason.invalidName) { try await players.edit(added.id, name: String(repeating: "鸟", count: 11), avatar: added.avatar) }
        try await players.edit(added.id, name: String(repeating: "鸟", count: 10), avatar: added.avatar)
    }
}
