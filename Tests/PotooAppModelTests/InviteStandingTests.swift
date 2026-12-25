import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct InviteStandingTests {
    let pass = RoomPass(room: "room-1", ticket: Data([1]), title: FakeSamples.lanternValley.title, gameName: "Lantern Valley", compatibility: RoomCompatibility(gameBuild: "lantern-1"))
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func invite(_ state: RoomInvite.State, life: TimeInterval = 3600) -> RoomInvite {
        RoomInvite(pass: pass, expires: now.addingTimeInterval(life), state: state)
    }

    @Test func anOpenRoomWithItsHostOnlineCanBeJoined() {
        #expect(InviteStanding(invite(.open(players: 1, capacity: 4)), hostIsOnline: true, now: now) == .open(players: 1, capacity: 4))
    }

    @Test func aClosedOrFullRoomOffersNothingWhateverElseIsKnown() {
        #expect(InviteStanding(invite(.closed), hostIsOnline: true, now: now) == .over(.roomClosed))
        #expect(InviteStanding(invite(.full), hostIsOnline: true, now: now) == .over(.roomFull))
        #expect(InviteStanding(invite(.closed), hostIsOnline: true, tried: .roomUnreachable, now: now) == .over(.roomClosed))
    }

    @Test func anInvitationPastItsTimeHasExpired() {
        #expect(InviteStanding(invite(.open(players: 1, capacity: 4), life: -1), hostIsOnline: true, now: now) == .over(.inviteExpired))
        #expect(InviteStanding(invite(.open(players: 1, capacity: 4), life: 0), hostIsOnline: true, now: now) == .over(.inviteExpired))
    }

    @Test func aRoomWhoseHostWentOfflineHasClosedThoughTheMessageSaysOpen() {
        #expect(InviteStanding(invite(.open(players: 1, capacity: 4)), hostIsOnline: false, now: now) == .over(.roomClosed))
    }

    @Test func aRoomThisDeviceCouldNotReachCanOnlyBeTriedAgain() {
        #expect(InviteStanding(invite(.open(players: 1, capacity: 4)), hostIsOnline: true, tried: .roomUnreachable, now: now) == .unreachable)
        #expect(InviteStanding(invite(.open(players: 1, capacity: 4)), hostIsOnline: true, tried: .roomClosed, now: now) == .over(.roomClosed))
    }

    @Test func aJoinThatFindsTheInvitationOverIsRememberedForItsCard() async throws {
        let scenario = try await FakeScenario.preview()
        let services = TestWorld.services(on: scenario.device)
        let room = try #require(await services.rooms.friendRooms().first)
        let invite = RoomInvite(pass: room.pass, expires: .distantPast, state: .open(players: room.players, capacity: room.capacity))
        _ = try await scenario.world.send(invite, from: FakeScenario.friend, to: [FakeScenario.player])

        let play = PlayModel(services: services)
        #expect(play.missedRooms.isEmpty)
        #expect(await play.join(room.pass) == .inviteExpired)
        #expect(play.missedRooms[room.pass.room] == .inviteExpired)
        #expect(InviteStanding(RoomInvite(pass: room.pass, expires: .distantFuture, state: invite.state), hostIsOnline: true, tried: play.missedRooms[room.pass.room]) == .over(.inviteExpired))
    }

    @Test func aGameThatFailsToStartInARoomSaysWhyAndLeavesThePlayerThere() async throws {
        let scenario = try await FakeScenario.preview()
        let services = TestWorld.services(on: scenario.device)
        let room = try #require(await services.rooms.friendRooms().first)
        await scenario.device.engine.failNextNetwork()

        let play = PlayModel(services: services)
        #expect(await play.join(room.pass) == nil)
        await play.start(in: room.pass.room)
        #expect(play.failure == .unsupported)
        #expect(await services.rooms.seated()?.id == room.pass.room)
        #expect(await services.sessions.current() == nil)
    }
}
