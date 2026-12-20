import Foundation
import PotooAppModel
import PotooTestWorld
import PotooFakes
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct InstallScreensTests {
    let lantern = FakeSamples.lanternValley
    let racers = FakeSamples.harborRacers

    @Test func aPlanStartsFromTheLatestVersionWithEveryAddOn() {
        let plan = InstallPlan(game: lantern, host: FakeScenario.hostPerson)
        #expect(plan.version?.display == "1.2.0")
        #expect(plan.choice().dlc == lantern.dlc.map(\.digest))
        #expect(plan.choice().update == lantern.versions.last?.update)
    }

    @Test func aPlanFromAChoiceKeepsItsVersionAndMods() throws {
        let mods = [ModSelection(entry: "autumn", version: 1, kind: .resourceMod, files: [])]
        let choice = PlayChoice(title: lantern.title, host: FakeScenario.hostPerson, base: lantern.base, update: nil, dlc: [], mods: mods, chosen: Date())
        let plan = try #require(InstallPlan(game: lantern, current: choice))
        #expect(plan.version?.display == "1.0.0")
        #expect(plan.addOns.isEmpty)
        #expect(plan.choice().mods == mods)
        #expect(InstallPlan(game: racers, current: choice) == nil)
    }

    @Test func addingFromAHostPreparesTheGameAndTakesItOffTheShelf() async throws {
        let services = try await TestWorld.services(.empty, deviceClass: .iPhone)
        let model = AddGameModel(services: services)
        await model.reload()
        let shelf = try #require(model.shelves.first)
        #expect(shelf.host.name == "Studio Mac")
        #expect(shelf.games.map(\.name) == ["Harbor Racers", "Lantern Valley"])

        #expect(await model.add(InstallPlan(game: lantern, host: shelf.host.id)))
        #expect(await services.library.item(lantern.title)?.choice?.update == lantern.versions.last?.update)
        await model.reload()
        #expect(model.shelves.first?.games.map(\.name) == ["Harbor Racers"])
        let installer = services.installer
        try await waitUntilAsync { await installer.state(of: lantern.title).current != nil }
    }

    @Test func theDetailNamesTheVersionTheGameComesFrom() async throws {
        let model = GameDetailModel(title: lantern.title, services: try await TestWorld.services(.standard, deviceClass: .iPhone))
        await model.reload()
        #expect(model.game?.isInstalled == true)
        #expect(model.source?.version == FakeSamples.lanternValley.versions.last)
        #expect(!model.canInstall)
        #expect(!model.canCancel)
    }

    @Test func theDetailShowsTheHostsBannerWhenItArrives() async throws {
        let world = try await FakeScenario.standard()
        let model = GameDetailModel(title: lantern.title, services: TestWorld.services(on: world.device))
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await waitUntil { model.game?.banner != nil }
        let banner = try #require(model.game?.banner)
        #expect(try Data(contentsOf: banner) == FakeSamples.bannerArt(of: lantern))
    }

    @Test func aGamePlayedWithOthersShowsItsFriendsRoomsOnItsPage() async throws {
        let world = try await FakeScenario.preview()
        let model = GameDetailModel(title: lantern.title, services: TestWorld.services(on: world.device))
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await waitUntil { !model.friendRooms.isEmpty }
        #expect(model.playsTogether)
        let entry = try #require(model.friendRooms.first)
        #expect(entry.room.host == FakeScenario.friend)
        #expect(entry.isJoinable)
    }

    @Test func aGameNotOnThisDeviceOffersNoPlayTogether() async throws {
        let model = GameDetailModel(title: racers.title, services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await model.reload()
        #expect(!model.playsTogether)
        #expect(model.friendRooms.isEmpty)
    }

    @Test func playTogetherOpensThePanelOnItsTogetherPage() async throws {
        let play = PlayModel(services: try await TestWorld.services(.standard, deviceClass: .iPhone))
        await play.playTogether(lantern.title)
        #expect(play.panel?.opening == .together)
        await play.play(lantern.title)
        #expect(play.panel?.opening == .choices)
    }

    @Test func rollingBackIsOfferedOnlyWhileANewVersionAwaitsItsFirstStart() async throws {
        let model = InstallOptionsModel(title: lantern.title, services: try await TestWorld.services(.standard, deviceClass: .iPhone))
        await model.load()
        #expect(!model.canRollBack)
    }

    @Test func aBuildInProgressShowsInDownloadsAndCanBeCancelled() async throws {
        let services = try await TestWorld.services(.preview, deviceClass: .iPhone)
        let downloads = DownloadsModel(services: services)
        await downloads.reload()
        let task = try #require(downloads.tasks.first)
        #expect(downloads.tasks.map(\.name) == ["Harbor Racers"])
        #expect(task.hostName == "Studio Mac")
        #expect(downloads.isActive)

        let detail = GameDetailModel(title: racers.title, services: services)
        await detail.reload()
        #expect(detail.canCancel)
        await detail.cancel()
        await downloads.reload()
        #expect(downloads.tasks.isEmpty)
    }

    @Test func choosingAnotherVersionChangesThePlayChoice() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .iPhone)
        let model = InstallOptionsModel(title: lantern.title, services: services)
        await model.load()
        #expect(!model.hasChanges)
        model.plan?.version = lantern.versions.first
        #expect(model.hasChanges)
        await model.apply()
        #expect(model.failure == nil)
        #expect(!model.hasChanges)
        #expect(await services.library.item(lantern.title)?.choice?.update == nil)
    }

    @Test func aGamesStorageIsSplitIntoItsPartsAndEachPartCanBeFreed() async throws {
        let world = try await FakeScenario.standard()
        let phone = world.device
        let model = InstallOptionsModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.load()
        let installed = try #require(model.storage)
        #expect(installed.game > 0)
        #expect(installed.previousVersion == nil && installed.caches == nil)
        #expect(installed.total == installed.game)

        await phone.engine.setCacheBytes(9_000, of: lantern.title)
        await model.load()
        #expect(model.storage?.caches?.bytes == 9_000)
        #expect(model.storage?.total == installed.game + 9_000)
        await model.clearCaches()
        #expect(model.failure == nil)
        #expect(model.storage?.caches == nil)
        #expect(model.storage?.game == installed.game)

        let first = try await phone.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        await phone.engine.session(first)?.end(.exited)
        await phone.sessions.waitUntilSettled(first)
        let old = try #require(await phone.installer.state(of: lantern.title).current?.request)
        var choice = try #require(await phone.library.choice(for: lantern.title))
        choice.dlc = [lantern.dlc[0].digest]
        choice.chosen = Date()
        try await phone.library.choose(choice)
        try await waitUntilAsync { await phone.installer.state(of: lantern.title).current?.request != old }
        await model.load()
        let updated = try #require(model.storage)
        let previous = try #require(updated.previousVersion)
        #expect(previous.bytes > 0)
        #expect(model.canRollBack)
        #expect(updated.total == updated.game + previous.bytes)

        await model.removePreviousVersion()
        #expect(model.failure == nil)
        #expect(model.storage?.previousVersion == nil)
        #expect(model.install?.fallback == nil && !model.canRollBack)
        #expect(model.install?.current != nil)
    }

    @Test func cachesStayWhileTheGameRuns() async throws {
        let world = try await FakeScenario.standard()
        let phone = world.device
        let model = InstallOptionsModel(title: lantern.title, services: TestWorld.services(on: phone))
        await phone.engine.setCacheBytes(9_000, of: lantern.title)
        await model.load()
        let id = try await phone.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        await model.clearCaches()
        #expect(model.failure?.code == Reason.busy.code)
        #expect(model.storage?.caches?.bytes == 9_000)
        await phone.engine.session(id)?.end(.exited)
        await phone.sessions.waitUntilSettled(id)
        await model.clearCaches()
        #expect(model.failure == nil)
        #expect(model.storage?.caches == nil)
    }
}

func waitUntilAsync(_ condition: () async -> Bool) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(30)
    while !(await condition()) {
        guard clock.now < deadline else {
            Issue.record("Timed out waiting")
            return
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}
