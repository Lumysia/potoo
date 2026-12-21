import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct InviteToPlayTests {
    let lantern = FakeSamples.lanternValley

    @Test func aChatInvitedToPlayGetsTheRoomItsGameOpensAndOnlyThatOne() async throws {
        let scenario = try await FakeScenario.standard()
        let app = AppModel(services: TestWorld.services(on: scenario.device))
        let play = app.play
        #expect(!(await play.inviteToHostedRoom(.person(FakeScenario.friend))))

        app.playTogether(lantern.title, inviting: .person(FakeScenario.friend))
        try await waitUntil { play.panel?.opening == .together }
        #expect(play.invitee == .person(FakeScenario.friend))
        let room = try #require(await play.openRoom(access: .allFriends, capacity: 4))
        #expect(play.invitee == nil && play.failure == nil)
        #expect(await scenario.world.messages(RoomInvite.self, for: FakeScenario.friend).count == 1)
        #expect(await scenario.world.messages(RoomInvite.self, for: FakeScenario.friend).last?.content.pass.room == room)

        #expect(await play.inviteToHostedRoom(.person(FakeScenario.friend)))
        #expect(await scenario.world.messages(RoomInvite.self, for: FakeScenario.friend).count == 2)
        #expect(play.failure == nil)
    }

    @Test func closingThePanelForgetsWhomItWouldHaveInvited() async throws {
        let scenario = try await FakeScenario.standard()
        let play = PlayModel(services: TestWorld.services(on: scenario.device))
        await play.playTogether(lantern.title, inviting: .person(FakeScenario.friend))
        #expect(play.invitee != nil)
        play.closePanel()
        #expect(play.invitee == nil)
        await play.playTogether(lantern.title)
        _ = try #require(await play.openRoom(access: .allFriends, capacity: 4))
        #expect(await scenario.world.messages(RoomInvite.self, for: FakeScenario.friend).isEmpty)
    }

    @Test func aPersonsPageClosesBeforeThePanelOpens() async throws {
        let scenario = try await FakeScenario.standard()
        let app = AppModel(services: TestWorld.services(on: scenario.device))
        app.friendProfile = FakeScenario.friend
        app.playTogether(lantern.title, inviting: .person(FakeScenario.friend))
        #expect(app.friendProfile == nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(app.play.panel == nil)
        app.profileClosed()
        try await waitUntil { app.play.panel != nil }
        #expect(app.play.invitee == .person(FakeScenario.friend))
    }

    @Test func onlyGamesThatOpenThePanelArePlayableTogether() async throws {
        let scenario = try await FakeScenario.standard()
        let app = AppModel(services: TestWorld.services(on: scenario.device))
        await app.library.reload()
        let games = app.library.games
        let playable = await app.play.playableTogether(games)
        #expect(playable.contains { $0.id == lantern.title })
        for game in playable {
            guard case .choose = await app.play.action(for: game.id) else {
                Issue.record("\(game.name) doesn't open the panel")
                continue
            }
        }
    }
}
