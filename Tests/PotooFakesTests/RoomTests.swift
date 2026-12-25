import Foundation
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing

@Suite(.watchdog(.seconds(20)))
struct RoomTests {
    let game = FakeSamples.lanternValley

    func openRoom(_ scenario: FakeScenario, access: RoomAccess = .allFriends) async throws -> (RoomState, SessionID) {
        let host = scenario.device
        let build = try #require(await host.installer.state(of: game.title).current)
        let room = try await host.rooms.open(RoomSpec(title: game.title, gameName: game.name.resolved(), compatibility: build.compatibility(gameplayMods: nil, sharedPlay: nil), capacity: 4, access: access), as: try await host.sessions.seat(for: game.title, in: .friends))
        let session = try await host.sessions.start(LaunchRequest(title: game.title, room: room.id), decisions: FakeLaunchDecisions())
        return (room, session)
    }

    @Test func friendsJoinFromStatusUntilTheRoomTurnsInviteOnly() async throws {
        let scenario = try await FakeScenario.standard()
        let friend = try await installedFriend(scenario)
        let (room, _) = try await openRoom(scenario)
        try await eventually { await !friend.rooms.friendRooms().isEmpty }
        let offered = try #require(await friend.rooms.friendRooms().first)
        #expect(offered.host == FakeScenario.player && offered.pass.room == room.id && offered.capacity == 4)
        #expect(await scenario.device.rooms.friendRooms().isEmpty, "your own room isn't a friend's")
        let pass = offered.pass
        let status = try #require(await scenario.world.statuses(RoomStatus.self).first { $0.person == FakeScenario.player })
        _ = try await friend.rooms.enter(.pass(pass), as: try await friend.sessions.seat(for: game.title, in: .friends))
        let joined = try await friend.sessions.start(LaunchRequest(title: game.title, room: room.id), decisions: FakeLaunchDecisions())
        #expect(await friend.engine.session(joined)?.plan.online?.seat == 2)
        await friend.sessions.showOverlay(true)
        #expect(await friend.engine.session(joined)?.received.last == .overlay(.shown(suspendsGame: false)), "a game in a room runs on under the overlay")

        try await scenario.device.rooms.setAccess(.inviteOnly, of: room.id)
        #expect(await scenario.world.activityTicket(of: status.device) == nil)
        try await eventually { await friend.rooms.friendRooms().isEmpty }
        await friend.engine.session(joined)?.end(.exited)
        await finish(scenario, room: room.id)
    }

    func finish(_ scenario: FakeScenario, room: RoomRef) async {
        if let session = await scenario.device.sessions.current() {
            await scenario.device.engine.session(session.id)?.end(.exited)
            await scenario.device.sessions.waitUntilSettled(session.id)
        }
        await scenario.device.rooms.close(room)
    }

    @Test func anInviteOnlyRoomIsListedOnThePersonsOtherDeviceAndNotForAFriend() async throws {
        let scenario = try await FakeScenario.standard()
        let friend = try await installedFriend(scenario)
        let tablet = try await FakeDevice.make(world: scenario.world, person: FakeScenario.player, deviceClass: .iPad, cloud: scenario.cloud, hosts: [])
        let (room, _) = try await openRoom(scenario, access: .inviteOnly)
        let listed = try #require(await tablet.rooms.friendRooms().first)
        #expect(listed.pass.room == room.id && listed.host == FakeScenario.player)
        #expect(await tablet.rooms.availability(of: listed.pass) == .available)
        #expect(await friend.rooms.friendRooms().isEmpty)
        #expect(await scenario.device.rooms.friendRooms().isEmpty)
        await finish(scenario, room: room.id)
        #expect(await tablet.rooms.friendRooms().isEmpty)
    }

    @Test func aNewLinkVoidsTheOldOneButKeepsPeopleInside() async throws {
        let scenario = try await FakeScenario.standard()
        let friend = try await installedFriend(scenario)
        let (room, _) = try await openRoom(scenario, access: .inviteOnly)
        let oldLink = try #require(await scenario.device.rooms.state(of: room.id)?.hosting?.pass).link()
        _ = try await friend.rooms.enter(.pass(try RoomPass(link: oldLink)), as: try await friend.sessions.seat(for: game.title, in: .friends))
        let joined = try await friend.sessions.start(LaunchRequest(title: game.title, room: room.id), decisions: FakeLaunchDecisions())

        let renewed = try await scenario.device.rooms.renewTicket(of: room.id)
        #expect(try renewed.link() != oldLink)
        #expect(await friend.rooms.availability(of: try RoomPass(link: oldLink)) == .unavailable(.roomNotAllowed))
        #expect(await friend.rooms.availability(of: renewed) == .available)
        #expect(await scenario.device.rooms.state(of: room.id)?.seats.seats.count == 2)
        await friend.engine.session(joined)?.end(.exited)
        await finish(scenario, room: room.id)
    }

    @Test func publicRoomsNeedConsentAndTheHostsApproval() async throws {
        let scenario = try await FakeScenario.standard()
        let host = scenario.device
        let stranger = try await installedFriend(scenario)
        let build = try #require(await host.installer.state(of: game.title).current)
        let spec = RoomSpec(title: game.title, gameName: game.name.resolved(), compatibility: build.compatibility(gameplayMods: nil, sharedPlay: nil), capacity: 3)
        let hostSeat = try await host.sessions.seat(for: game.title, in: .public)
        await #expect(throws: Reason.publicConsentRequired) { try await host.rooms.openPublic(spec, as: hostSeat, consented: false) }
        let room = try await host.rooms.openPublic(spec, as: hostSeat, consented: true)
        #expect(room.kind == .public)
        #expect(room.seats.seats[0].person != FakeScenario.player, "a public room runs under a temporary identity")

        let listing = try #require(await stranger.rooms.publicRooms(title: game.title, compatibility: build.compatibility(gameplayMods: nil, sharedPlay: nil)).first)
        let request = SeatRequest(title: game.title, userSlot: .primary, account: "account-guest", name: "Guest", compatibility: listing.details.compatibility)
        await #expect(throws: Reason.publicConsentRequired) { try await stranger.rooms.enter(.publicRoom(listing, consented: false), as: request) }

        let withdrawn = Task { await attempt { () async throws(Reason) in try await stranger.rooms.enter(.publicRoom(listing, consented: true), as: request) } }
        try await eventually { await host.rooms.state(of: room.id)?.hosting?.requests.count == 1 }
        withdrawn.cancel()
        await #expect(throws: Reason.cancelled) { try await withdrawn.value.get() }
        #expect(await host.rooms.state(of: room.id)?.hosting?.requests.isEmpty == true)

        async let denied = attempt { () async throws(Reason) in try await stranger.rooms.enter(.publicRoom(listing, consented: true), as: request) }
        try await eventually { await host.rooms.state(of: room.id)?.hosting?.requests.count == 1 }
        try await host.rooms.deny(try #require(await host.rooms.state(of: room.id)?.hosting?.requests.first), in: room.id)
        let refusal = await denied
        #expect(throws: Reason.roomNotAllowed) { try refusal.get() }

        async let approved = attempt { () async throws(Reason) in try await stranger.rooms.enter(.publicRoom(listing, consented: true), as: request) }
        try await eventually { await host.rooms.state(of: room.id)?.hosting?.requests.count == 1 }
        try await host.rooms.approve(try #require(await host.rooms.state(of: room.id)?.hosting?.requests.first), in: room.id)
        let seat = try await approved.get()
        #expect(seat.seat == 2)
        #expect(seat.seats.seats[1].person != FakeScenario.friend, "guests use a temporary identity too")

        await stranger.rooms.hide(listing)
        #expect(await stranger.rooms.publicRooms(title: game.title, compatibility: build.compatibility(gameplayMods: nil, sharedPlay: nil)).isEmpty)
        await host.rooms.close(room.id)
    }

    @Test func kickedPlayersCanReturnBlockedOnesCannot() async throws {
        let scenario = try await FakeScenario.standard()
        let friend = try await installedFriend(scenario)
        let (room, _) = try await openRoom(scenario)
        let pass = try #require(await scenario.device.rooms.state(of: room.id)?.hosting?.pass)
        let request = SeatRequest(title: game.title, userSlot: .primary, account: "account-guest", name: "Guest", compatibility: pass.compatibility)
        _ = try await friend.rooms.enter(.pass(pass), as: request)
        try await scenario.device.rooms.remove(seat: 2, from: room.id)
        #expect(await scenario.device.rooms.state(of: room.id)?.seats.seats.count == 1)
        _ = try await friend.rooms.enter(.pass(pass), as: request)
        try await scenario.device.rooms.block(seat: 2, in: room.id)
        await #expect(throws: Reason.roomNotAllowed) { try await friend.rooms.enter(.pass(pass), as: request) }
        await finish(scenario, room: room.id)
    }

    @Test func previewsHaveSomethingOnEveryPanel() async throws {
        let scenario = try await FakeScenario.preview()
        let phone = scenario.device
        #expect(await !phone.installer.state(of: game.title).awaitingFirstLaunch)
        #expect(await phone.installer.state(of: FakeSamples.harborRacers.title).preparation != nil)
        #expect(await scenario.world.statuses(RoomStatus.self).contains { $0.person == FakeScenario.friend })
        #expect(await phone.workshop.items(for: game.title).count == 1)
        try await scenario.host.release()
        await phone.installer.waitUntilIdle(FakeSamples.harborRacers.title)
        if let friend = scenario.friendDevice, let session = await friend.sessions.current() {
            await friend.engine.session(session.id)?.end(.exited)
            await friend.sessions.waitUntilSettled(session.id)
        }
    }
}

func attempt<Value>(_ body: () async throws(Reason) -> Value) async -> Result<Value, Reason> {
    do {
        return .success(try await body())
    } catch {
        return .failure(error)
    }
}
