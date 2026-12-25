import Foundation
import PotooAppModel
import PotooTestWorld
import PotooFakes
import PotooInterface
import PotooTestSupport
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
        #expect(room.state?.capacity == 4)
        #expect(room.link != nil)
        #expect(room.lobby?.players == 1)
        #expect(room.lobby?.start == .ready)

        await play.start(in: id)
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
        #expect(room.state?.isClosed == true)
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
        try await eventually { play.hostedRoom == nil }
    }

    @Test func aFriendsOpenRoomShowsInThePanelAndJoiningEntersIt() async throws {
        let world = try await FakeScenario.preview()
        let play = PlayModel(services: TestWorld.services(on: world.device))
        await play.play(lantern.title)
        let following = Task { await play.followPanel() }
        defer { following.cancel() }
        try await eventually { !play.friendRooms.isEmpty }
        let entry = try #require(play.friendRooms.first)
        let room = entry.room
        #expect(room.host == FakeScenario.friend)
        #expect(entry.isJoinable)
        let detail = GameDetailModel(title: lantern.title, services: TestWorld.services(on: world.device))
        await detail.reload()
        #expect(detail.friendRooms == play.friendRooms)

        #expect(await play.join(room.pass) == nil)
        #expect(play.failure == nil)
        #expect(play.panel?.opening == .room(room.pass.room))
        #expect(play.roomToShow == room.pass.room)
        #expect(await world.device.sessions.current() == nil)

        let model = play.room(room.pass.room)
        await model.reload()
        #expect(model.state?.isHost == false && model.lobby?.start == .ready)
        await play.start(in: room.pass.room)
        #expect(play.failure == nil && play.panel == nil && play.roomToShow == nil)
        #expect(await world.device.sessions.current()?.room == room.pass.room)

        await play.quit()
        try await eventually { await world.device.sessions.current() == nil }
        await model.reload()
        #expect(model.state?.isSeated == true)
        await model.leave()
        #expect(await world.device.rooms.seated() == nil)
    }

    @Test func expiredPassDisablesJoinOnBothScreens() async throws {
        let scenario = try await FakeScenario.preview()
        let services = TestWorld.services(on: scenario.device)
        let rooms = await services.rooms.friendRooms()
        let room = try #require(rooms.first)
        let invite = RoomInvite(pass: room.pass, expires: .distantPast, state: .open(players: room.players, capacity: room.capacity))
        _ = try await scenario.world.send(invite, from: FakeScenario.friend, to: [FakeScenario.player])
        let detail = GameDetailModel(title: lantern.title, services: services)
        await detail.reload()
        let entry = try #require(detail.friendRooms.first)
        #expect(entry.unavailable == .inviteExpired)
        #expect(!entry.isJoinable)

        let play = PlayModel(services: services)
        await play.play(lantern.title)
        let following = Task { await play.followPanel() }
        defer { following.cancel() }
        try await eventually { !play.friendRooms.isEmpty }
        #expect(play.friendRooms == detail.friendRooms)
        #expect(await play.join(room.pass) == .inviteExpired)
        #expect(await scenario.device.sessions.current() == nil)
    }
}
