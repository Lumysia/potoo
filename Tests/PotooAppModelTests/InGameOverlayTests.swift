import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct InGameOverlayTests {
    let lantern = FakeSamples.lanternValley
    let frameRate: SettingID = "engine.fake.frame-rate"

    @Test func theGamesMenuButtonOpensTheOverlayOverASuspendedGame() async throws {
        let device = try await FakeScenario.standard().device
        await device.engine.setLiveSettings([frameRate])
        let model = PlayModel(services: TestWorld.services(on: device))
        let following = Task { await model.followOverlay() }
        defer { following.cancel() }
        let id = try await device.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        let game = try #require(await device.engine.session(id))

        await game.requestOverlay()
        try await eventually { model.overlay != nil }
        let overlay = try #require(model.overlay)
        #expect(overlay.gameName == "Lantern Valley")
        #expect(overlay.offersScreenshot)
        try await eventually { await game.received.last == .overlay(.shown(suspendsGame: true)) }

        await model.closeOverlay()
        #expect(model.overlay == nil)
        #expect(await game.received.last == .overlay(.hidden))
    }

    @Test func theControllersChordOpensTheSameOverlayOnlyWhileAGameRuns() async throws {
        let device = try await FakeScenario.standard().device
        let model = PlayModel(services: TestWorld.services(on: device))
        await model.openOverlay()
        #expect(model.overlay == nil)
        let id = try await device.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        let game = try #require(await device.engine.session(id))

        await model.openOverlay()
        #expect(model.overlay?.gameName == "Lantern Valley")
        #expect(await game.received.last == .overlay(.shown(suspendsGame: true)))
    }

    @Test func adjustingASettingKeepsItForTheGameAndAppliesItAtOnce() async throws {
        let device = try await FakeScenario.standard().device
        await device.engine.setLiveSettings([frameRate])
        let services = TestWorld.services(on: device)
        let model = PlayModel(services: services)
        let following = Task { await model.followOverlay() }
        defer { following.cancel() }
        let id = try await device.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        let game = try #require(await device.engine.session(id))
        await game.requestOverlay()
        try await eventually { model.overlay != nil }

        let adjustments = try #require(model.overlay?.adjustments)
        await adjustments.reload()
        let rows = try #require(adjustments.page).sections.flatMap(\.rows)
        #expect(rows.map(\.definition.id) == [frameRate])
        #expect(adjustments.page?.more.isEmpty == true)

        await adjustments.set(try #require(rows.first), to: .int(60))
        #expect(adjustments.failure == nil)
        #expect(await services.settings.value(of: frameRate, for: lantern.title)?.value == .int(60))
        #expect(await game.received.contains(.setting(frameRate, .int(60))))
        #expect(adjustments.pendingEffect == nil)
    }

    @Test func aScreenshotIsTakenOfTheGameOnceTheOverlayCloses() async throws {
        let device = try await FakeScenario.standard().device
        let model = PlayModel(services: TestWorld.services(on: device))
        let following = Task { await model.followOverlay() }
        defer { following.cancel() }
        let id = try await device.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        let game = try #require(await device.engine.session(id))
        await game.requestOverlay()
        try await eventually { model.overlay != nil }
        #expect(model.overlay?.adjustments == nil)

        await model.takeScreenshot()
        #expect(model.overlay == nil)
        #expect(Array(await game.received.suffix(2)) == [.screenshot, .overlay(.hidden)])
    }

    @Test func anAmiiboGoesOnTheReaderAndTheGameResumesToReadIt() async throws {
        let device = try await FakeScenario.standard().device
        let model = PlayModel(services: TestWorld.services(on: device))
        let following = Task { await model.followOverlay() }
        defer { following.cancel() }
        let id = try await device.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        let game = try #require(await device.engine.session(id))
        await game.requestOverlay()
        try await eventually { model.overlay != nil }
        let amiibo = try #require(model.overlay?.amiibo)
        #expect(amiibo.canScan)

        let dump = URL(fileURLWithPath: "/tmp/figure.bin")
        await amiibo.scan(StoredAmiibo(id: "figure.bin", name: "Figure", file: dump))
        #expect(model.overlay == nil && amiibo.failure == nil)
        #expect(Array(await game.received.suffix(2)) == [.scanAmiibo(dump), .overlay(.hidden)])
    }

    @Test func aFriendIsInvitedOnceIntoTheRoomTheGameHosts() async throws {
        let scenario = try await FakeScenario.standard()
        let model = PlayModel(services: TestWorld.services(on: scenario.device))
        let following = Task { await model.followOverlay() }
        defer { following.cancel() }
        await model.play(lantern.title)
        let room = try #require(await model.openRoom(access: .allFriends, capacity: 4))
        await model.start(in: room)
        await scenario.device.sessions.requestOverlay()
        try await eventually { model.overlay != nil }
        let overlay = try #require(model.overlay)

        await overlay.refreshHostedRoom()
        #expect(overlay.hostedRoom?.id == room)
        #expect(overlay.canInvite(.person(FakeScenario.friend)))

        await overlay.invite(.person(FakeScenario.friend))
        #expect(overlay.failure == nil)
        #expect(overlay.invited == [.person(FakeScenario.friend)])
        #expect(!overlay.canInvite(.person(FakeScenario.friend)))
        #expect(await scenario.world.messages(RoomInvite.self, for: FakeScenario.friend).last?.content.pass.room == room)
    }

    @Test func aGameStartedAloneHasNoRoomToInviteInto() async throws {
        let scenario = try await FakeScenario.standard()
        let model = PlayModel(services: TestWorld.services(on: scenario.device))
        let following = Task { await model.followOverlay() }
        defer { following.cancel() }
        await model.play(lantern.title)
        await model.playOffline()
        await scenario.device.sessions.requestOverlay()
        try await eventually { model.overlay != nil }
        let overlay = try #require(model.overlay)

        await overlay.refreshHostedRoom()
        #expect(overlay.hostedRoom == nil)
        #expect(!overlay.canInvite(.person(FakeScenario.friend)))
    }

    @Test func quittingEndsTheSessionAndTheOverlayWithIt() async throws {
        let device = try await FakeScenario.standard().device
        let model = PlayModel(services: TestWorld.services(on: device))
        let following = Task { await model.followOverlay() }
        defer { following.cancel() }
        let id = try await device.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        await device.engine.session(id)?.requestOverlay()
        try await eventually { model.overlay != nil }

        await model.overlay?.quit()
        try await eventually { model.overlay == nil }
        #expect(await device.sessions.current() == nil)
    }

    @Test(arguments: [[], [.cheats], [.amiibo], [.cheats, .amiibo]] as [Set<Capability>])
    func theOverlayOffersOnlyWhatTheEngineCanDo(_ capabilities: Set<Capability>) async throws {
        let device = try await FakeScenario.standard().device
        await device.engine.setCapabilities(capabilities)
        let model = PlayModel(services: TestWorld.services(on: device))
        _ = try await device.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        await model.openOverlay()
        let overlay = try #require(model.overlay)
        #expect((overlay.cheats != nil) == capabilities.contains(.cheats))
        #expect((overlay.amiibo != nil) == capabilities.contains(.amiibo))
    }
}
