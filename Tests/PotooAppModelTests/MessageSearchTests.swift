import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooBurrow
import PotooFakes
import PotooTestSupport
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct MessageSearchTests {
    private func world() async throws -> (AppModel, Burrow, FriendsModel) {
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let burrow = try #require(app.identity.burrow)
        return (app, burrow, app.friends(on: burrow))
    }

    @Test func messagesAreFoundInEveryChatTheNewestFirst() async throws {
        let (_, burrow, model) = try await world()
        let friend = try #require(burrow.friends.directory.friends.first)
        let first = try await burrow.conversations.send(Draft(.text("The quokka cup starts at eight")), to: .own)
        let second = try await burrow.conversations.send(Draft(.text("Bring a Quokka")), to: .pair(friend.id))

        await model.messages.find(" quokka ")
        #expect(Set(model.messages.found.map(\.id)) == [first, second])
        #expect(Set(model.messages.found.map(\.scope)) == [.own, .pair(friend.id)])
        let times = model.messages.found.map(\.message.sentAt)
        #expect(times == times.sorted(by: >))

        await model.messages.find("")
        #expect(model.messages.found.isEmpty)
    }

    @Test func aSearchInAChatStaysInThatChat() async throws {
        let (_, burrow, _) = try await world()
        let friend = try #require(burrow.friends.directory.friends.first)
        _ = try await burrow.conversations.send(Draft(.text("Quokka")), to: .own)
        let theirs = try await burrow.conversations.send(Draft(.text("Quokka")), to: .pair(friend.id))
        let search = MessageSearch(burrow: burrow) { [.pair(friend.id)] }
        await search.find("quokka")
        #expect(search.found.map(\.id) == [theirs])
    }

    @Test func aSearchThatWasTypedOverChangesNothing() async throws {
        let (_, burrow, model) = try await world()
        _ = try await burrow.conversations.send(Draft(.text("Quokka")), to: .own)
        let outdated = Task { await model.messages.find("quokka") }
        outdated.cancel()
        await outdated.value
        #expect(model.messages.found.isEmpty)
        #expect(model.messages.query.isEmpty)
    }

    @Test func aFoundMessageOpensItsChatAndIsLoadedHoweverOldItIs() async throws {
        let (app, burrow, model) = try await world()
        let friend = try #require(burrow.friends.directory.friends.first)
        let scope = Scope.pair(friend.id)
        let old = try await burrow.conversations.send(Draft(.text("Quokka")), to: scope)
        for number in 0..<120 { _ = try await burrow.conversations.send(Draft(.text("Later \(number)")), to: scope) }
        await model.messages.find("quokka")
        let found = try #require(model.messages.found.first)

        app.show(found)
        #expect(app.section == .friends)
        #expect(app.friendsDestination == .chat(scope))
        #expect(app.messageToShow == found)

        app.friendsDestination = nil
        #expect(app.messageToShow == nil)

        let view = await model.open(scope)
        #expect(await model.load(old, in: view))
        #expect(view.messages.contains { $0.id == old })

        try await burrow.conversations.deleteForMe(old)
        try await eventually { !view.messages.contains { $0.id == old } }
        #expect(await !model.load(old, in: view))
    }

    @Test func anExcerptStartsShortlyBeforeTheMatch() {
        let query = SearchQuery("quokka")
        #expect(query.excerpt(of: "A Quokka\nsmiles") == "A Quokka smiles")
        #expect(query.excerpt(of: "No match here") == "No match here")
        let long = "We talked for a very long time about everything and then a quokka walked by"
        #expect(query.excerpt(of: long) == "…about everything and then a quokka walked by")
    }
}
