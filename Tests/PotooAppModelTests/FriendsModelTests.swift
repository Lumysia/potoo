import Foundation
import PotooAppModel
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

    @Test func aMistypedFriendCodeIsRefusedBeforeAnyLookup() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.friends(on: try #require(app.identity.burrow))
        #expect(await model.lookUp(code: "not a code") == nil)
        #expect(model.failure == .invalid)
    }
}
