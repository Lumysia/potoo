import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooFakes
import PotooTestWorld
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct FriendsModelTests {
    @Test func friendsAndChatsFilterByName() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let burrow = try #require(app.identity.burrow)
        let model = app.friends(on: burrow)
        try await waitUntil { !model.friends.isEmpty }
        #expect(model.friends.map(\.displayName).sorted() == ["Juno", "Mira", "Tom"])
        #expect(model.requests.map(\.displayName) == ["Kai"])
        model.searchText = "mir"
        #expect(model.friends.map(\.displayName) == ["Mira"])
        #expect(model.chats.allSatisfy { FriendsModel.name(in: $0.title)?.localizedStandardContains("mir") == true })
    }

    @Test func losingTheNetworkShowsTheDeviceOfflineUntilItIsBack() async throws {
        let services = try await TestWorld.services(.preview, deviceClass: .iPhone)
        let device = try #require(services.system.device as? FakeDeviceStatus)
        let app = AppModel(services: services)
        let model = app.friends(on: try #require(app.identity.burrow))
        let following = Task { await model.follow() }
        defer { following.cancel() }
        device.setOnline(false)
        try await waitUntil { model.isOffline }
        device.setOnline(true)
        try await waitUntil { !model.isOffline }
    }

    @Test func aChatOpensWithItsMessagesAndMarksWhatOthersSaidRead() async throws {
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let burrow = try #require(app.identity.burrow)
        let model = app.friends(on: burrow)
        let friend = try #require(burrow.friends.directory.friends.first).id
        let scope = Scope.pair(friend)
        let theirs = fake.receive(.text("Ready when you are"), from: friend)
        let mine = try await burrow.conversations.send(Draft(.text("On my way")), to: scope)
        #expect(burrow.conversations.list.items.first { $0.id == scope }?.unread == 1)
        let waiting = { burrow.conversations.list.unreadTotal + burrow.friends.directory.requests.count }
        #expect(app.friendsBadge == waiting() && waiting() > 0)

        let shown = await model.open(scope)
        #expect(shown.messages.contains { $0.id == theirs.id })
        await model.markRead(in: shown)

        let view = await burrow.conversations.open(scope)
        try await view.loadOlder()
        #expect(view.messages.first { $0.id == theirs.id }?.isRead == true)
        #expect(view.messages.contains { $0.id == mine })
        #expect(burrow.conversations.list.items.first { $0.id == scope }?.unread == 0)
        #expect(model.failure == nil)
        #expect(app.friendsBadge == waiting())
    }

    @Test func aMistypedFriendCodeIsRefusedBeforeAnyLookup() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.friends(on: try #require(app.identity.burrow))
        #expect(await model.lookUp(code: "not a code") == nil)
        #expect(model.failure == .invalid)
    }
}
