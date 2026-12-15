import Foundation
import PotooAppModel
import PotooTestWorld
import PotooFakes
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct RoomModelTests {
    let lantern = FakeSamples.lanternValley

    @Test func aRoomOpensForAllFriendsAndTheHostStartsTheGameInIt() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .mac)
        let play = PlayModel(services: services)
        await play.play(lantern.title)
        let id = try #require(await play.openRoom(access: .allFriends, capacity: 4))

        let room = play.room(id)
        await room.reload()
        #expect(room.state?.isHost == true)
        #expect(room.access == .allFriends)
        #expect(room.state?.spec.capacity == 4)
        #expect(room.link != nil)

        await play.startHosting(id)
        #expect(play.failure == nil)
        #expect(play.panel == nil)
        #expect(await services.sessions.current()?.room == id)
    }

    @Test func theHostSwitchesAccessAndGetsANewLink() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .mac)
        let play = PlayModel(services: services)
        await play.play(lantern.title)
        let room = play.room(try #require(await play.openRoom(access: .allFriends, capacity: 4)))
        await room.reload()
        let first = room.link

        await room.setAccess(.inviteOnly)
        #expect(room.access == .inviteOnly)
        await room.renewLink()
        #expect(room.failure == nil)
        #expect(room.link != first)

        await room.leave()
        #expect(room.state?.isClosed ?? true)
    }

    @Test func aRoomTheHostWalkedAwayFromStaysInThePanelAndASecondOneNamesIt() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .iPhone)
        let play = PlayModel(services: services)
        await play.play(lantern.title)
        let following = Task { await play.followPanel() }
        defer { following.cancel() }
        let id = try #require(await play.openRoom(access: .allFriends, capacity: 4))
        #expect(play.hostedRoom?.id == id)

        #expect(await play.openRoom(access: .allFriends, capacity: 4) == nil)
        #expect(play.failure == nil)
        #expect(play.roomInTheWay?.id == id)
        #expect(await services.rooms.joined() == [id])

        play.closePanel()
        await play.play(lantern.title)
        #expect(play.hostedRoom?.id == id)

        #expect(await play.openPublicRoom(capacity: 4) == nil)
        #expect(play.roomInTheWay?.id == id)
        await play.closeHostedRoom(id)
        #expect(play.roomInTheWay == nil)
        #expect(play.hostedRoom == nil)
        let next = try #require(await play.openRoom(access: .inviteOnly, capacity: 2))
        #expect(next != id)
        #expect(play.hostedRoom?.id == next)

        await play.room(next).leave()
        try await waitUntil { play.hostedRoom == nil }
    }

    @Test func aFriendsOpenRoomShowsInThePanelAndJoiningEntersIt() async throws {
        let world = try await FakeScenario.preview()
        let play = PlayModel(services: TestWorld.services(on: world.device))
        await play.play(lantern.title)
        let following = Task { await play.followPanel() }
        defer { following.cancel() }
        try await waitUntil { !play.friendRooms.isEmpty }
        let room = try #require(play.friendRooms.first)
        #expect(room.host == FakeScenario.friend)
        #expect(play.fits(room))

        #expect(await play.join(room.pass) == nil)
        #expect(play.failure == nil)
        #expect(await world.device.sessions.current()?.room == room.pass.room)
    }
}
