import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct FriendProfileModelTests {
    private func open(_ name: String) async throws -> (FriendProfileModel, Burrow, AppModel) {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let burrow = try #require(app.identity.burrow)
        let friend = try #require(burrow.friends.directory.friends.first { $0.profile.name == name })
        return (app.profile(of: PotooInterface.PersonID(friend.id.description), on: burrow), burrow, app)
    }

    @Test func aNicknameReplacesTheNameAndEmptyingItBringsTheNameBack() async throws {
        let (model, _, _) = try await open("Mira")
        #expect(model.person?.displayName == "Mira" && model.profileName == nil)
        await model.setNickname("  Mimi ")
        #expect(model.person?.displayName == "Mimi" && model.profileName == "Mira")
        await model.setNickname("")
        #expect(model.person?.displayName == "Mira" && model.profileName == nil)
        #expect(model.failure == nil)
    }

    @Test func mutingBlockingAndRemovingChangeTheRelationship() async throws {
        let (model, burrow, app) = try await open("Juno")
        #expect(model.person?.isMuted == true)
        await model.setMuted(false)
        #expect(model.person?.isMuted == false)
        await model.setBlocked(true)
        #expect(model.isBlocked && !model.isFriend)
        let friends = app.friends(on: burrow)
        #expect(friends.blocked.map(\.displayName) == ["Juno"])
        await model.setBlocked(false)
        #expect(!model.isBlocked && !model.isFriend)
        #expect(friends.blocked.isEmpty)
        let id = try #require(model.person?.id)
        #expect(await model.remove())
        #expect(burrow.friends.directory.friends.contains { $0.id == id } == false)
        #expect(model.failure == nil)
    }

    @Test func theSafetyCodeIsLoadedOnRequest() async throws {
        let (model, _, _) = try await open("Mira")
        #expect(model.safetyWords == nil)
        await model.loadSafetyCode()
        #expect(model.failure == nil)
        #expect(model.safetyWords?.isEmpty == false)
    }

    @Test func aFriendIsInvitedIntoTheRoomThePlayerHosts() async throws {
        let (model, _, app) = try await open("Mira")
        let following = Task { await model.follow() }
        defer { following.cancel() }
        #expect(!model.canInvite)
        await app.play.play(FakeSamples.lanternValley.title)
        let room = try #require(await app.play.openRoom(access: .inviteOnly, capacity: 4))
        try await until { model.hostedRoom == room }
        #expect(model.canInvite && !model.isInvited)
        #expect(await model.invite() == nil)
        #expect(model.isInvited)
        await app.play.room(room).leave()
        try await until { model.hostedRoom == nil }
        #expect(!model.canInvite && !model.isInvited)
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    @Test func aFriendsPostsAreTheirsOnly() async throws {
        let (model, burrow, _) = try await open("Mira")
        _ = try await burrow.moments.feed.loadOlder()
        #expect(model.moments.allSatisfy { $0.author == model.person?.id })
    }
}
