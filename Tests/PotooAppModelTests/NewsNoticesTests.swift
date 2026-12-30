import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct NewsNoticesTests {
    @Test func aCommentIsToldUnlessItsPostIsOnScreen() async throws {
        let (app, fake, notifier, running) = try await NoticesTests.running()
        defer { running.cancel() }
        let friend = try #require(fake.burrow.friends.directory.friends.first { !$0.isMuted }).id
        let mine = try await fake.burrow.moments.post("Cleared the tower", attachments: [], to: .friends([friend]))
        let thread = "moment-\(mine)"

        let first = try fake.receiveComment("Nice run", on: mine, from: friend)
        try await eventually { await notifier.thread(thread)?.body == "Nice run" }
        let shown = try #require(await notifier.thread(thread))
        #expect(shown.kind == .comment)
        await app.answer(.open, link: shown.link, action: nil, overGame: false)
        #expect(app.section == .activity)
        #expect(app.momentToShow == mine)

        try await fake.burrow.moments.comment("Thanks", attachments: [], replyTo: first.id, on: mine)
        let answer = try #require(fake.burrow.moments.feed.moments.first { $0.id == mine }?.comments.last).id
        let page = Task { await app.notices.keepSeen(mine, isShown: true) }
        try await eventually { await notifier.thread(thread) == nil }
        _ = try fake.receiveComment("Again tonight?", on: mine, from: friend)
        let group = fake.addMe(toGroupNamed: "Sunday Racers", by: friend)
        try await eventually { await notifier.thread("group-added-\(group)") != nil }
        #expect(await notifier.thread(thread) == nil)
        page.cancel()
        await page.value
        _ = try fake.receiveComment("Any time", replyTo: answer, on: mine, from: friend)
        try await eventually { await notifier.thread(thread) != nil }
        #expect(await notifier.thread(thread)?.body == "reply: Any time")
    }

    @Test func aPostThatIsGoneIsNotLookedForForEver() async throws {
        let (app, fake, _, running) = try await NoticesTests.running()
        defer { running.cancel() }
        let friend = try #require(fake.burrow.friends.directory.friends.first).id
        let moments = try app.moments(on: fake.burrow)
        let mine = try await fake.burrow.moments.post("Cleared the tower", attachments: [], to: .friends([friend]))
        async let other = moments.find(mine)
        #expect(await moments.find(mine))
        #expect(await other)
        try await fake.burrow.moments.delete(mine)
        #expect(await !moments.find(mine))
    }

    @Test func beingAddedToAGroupLeadsToItsChat() async throws {
        let (_, fake, notifier, running) = try await NoticesTests.running()
        defer { running.cancel() }
        let friend = try #require(fake.burrow.friends.directory.friends.first).id
        let group = fake.addMe(toGroupNamed: "Sunday Racers", by: friend)
        try await eventually { await notifier.thread("group-added-\(group)")?.body == "Sunday Racers" }
        #expect(await notifier.thread("group-added-\(group)")?.link == AppRoute.groupChat(GroupRef(group)).url)
    }

    @Test func aDeviceAskingToJoinIsToldUntilItIsAnswered() async throws {
        let (app, fake, notifier, running) = try await NoticesTests.running()
        defer { running.cancel() }
        let request = fake.requestDevice(named: "Tablet")
        try await eventually { await notifier.thread("device-request")?.body == "Tablet" }
        await app.answer(.open, link: await notifier.thread("device-request")?.link, action: nil, overGame: false)
        #expect(app.presented == .devices)
        #expect(app.devices(on: fake.burrow).requests == [request])
        let second = fake.requestDevice(named: "Laptop")
        try await eventually { await notifier.thread("device-request")?.body == "Laptop" }
        await app.devices(on: fake.burrow).deny(second)
        try await eventually { await notifier.thread("device-request")?.body == "Tablet" }
        await app.devices(on: fake.burrow).deny(request)
        try await eventually { await notifier.thread("device-request") == nil }
    }

    @Test func aFriendsNewIdentityIsToldUntilItIsConfirmed() async throws {
        let (app, fake, notifier, running) = try await NoticesTests.running()
        defer { running.cancel() }
        #expect(!app.notifications().kinds.contains(.security))
        let friend = try #require(fake.burrow.friends.directory.friends.first).id
        try fake.changeIdentity(of: friend)
        try await eventually { await notifier.thread("identity-\(friend)")?.kind == .security }
        #expect(await notifier.thread("identity-\(friend)")?.link == AppRoute.friend(PersonRef(friend)).url)
        try await fake.burrow.identity.confirmIdentity(of: friend)
        try await eventually { await notifier.thread("identity-\(friend)") == nil }
    }

    @Test func aDeviceTheMainDeviceAddedIsToldOnTheOthers() async throws {
        let (app, fake, notifier, running) = try await NoticesTests.running()
        defer { running.cancel() }
        let devices = fake.burrow.identity.devices
        let other = try #require(devices.all.first { !$0.isThisDevice })
        try await fake.burrow.identity.handOverKeeper(to: other.id)
        let before = Set(devices.all.map(\.id))
        try await fake.burrow.identity.approve(fake.requestDevice(named: "Tablet"))
        let added = try #require(devices.all.first { !before.contains($0.id) })
        try await eventually { await notifier.thread("added-device-\(added.id)")?.kind == .security }
        #expect(await notifier.thread("added-device-\(added.id)")?.link == AppRoute.devices.url)
        _ = app
    }

    @Test func someoneWaitingInMyPublicRoomIsToldUntilTheyAreLetIn() async throws {
        let scenario = try await FakeScenario.standard()
        let host = scenario.device
        let app = AppModel(services: TestWorld.services(on: host))
        app.notices.settle = .zero
        app.notices.wording = NoticesTests.wording
        let running = Task { await app.run() }
        defer { running.cancel() }
        let game = FakeSamples.lanternValley
        let build = try #require(await host.installer.state(of: game.title).current)
        let compatibility = build.compatibility(gameplayMods: nil, sharedPlay: nil)
        let seat = try await host.sessions.seat(for: game.title, in: .public)
        let room = try await host.rooms.openPublic(RoomSpec(title: game.title, gameName: "Lantern Valley", compatibility: compatibility, capacity: 3), as: seat, consented: true)
        try await eventually { app.play.now?.room?.id == room.id }

        let stranger = try await FakeDevice.make(world: scenario.world, person: FakeScenario.friend, deviceClass: .mac, cloud: FakeSaveCloud(), hosts: [scenario.host])
        try await stranger.install(game, like: host)
        let listing = try #require(await stranger.rooms.publicRooms(title: game.title, compatibility: compatibility).first)
        let request = SeatRequest(title: game.title, userSlot: .primary, account: "account-guest", name: "Guest", compatibility: compatibility)
        let entering = Task { try await stranger.rooms.enter(.publicRoom(listing, consented: true), as: request) }
        let thread = "room-request-\(room.id.rawValue)"
        try await eventually { await host.notifier.thread(thread)?.body == "Lantern Valley" }
        #expect(await host.notifier.thread(thread)?.link == AppRoute.room(room.id).url)
        try await host.rooms.approve(try #require(await host.rooms.state(of: room.id)?.hosting?.requests.first), in: room.id)
        _ = try await entering.value
        try await eventually { await host.notifier.thread(thread) == nil }
    }
}
