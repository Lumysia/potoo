import Foundation
import PotooAppModel
import PotooTestWorld
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct LibraryModelTests {
    @Test func anEmptyLibraryLoads() async throws {
        let model = LibraryModel(services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        await model.reload()
        #expect(model.isLoaded)
        #expect(model.games.isEmpty)
        #expect(model.shown.isEmpty)
    }

    @Test func aHostsGamesAreOfferedUntilTheyAreInTheLibrary() async throws {
        let services = try await TestWorld.services(.empty, deviceClass: .iPhone)
        let model = LibraryModel(services: services)
        await model.reload()
        let shelf = try #require(model.shelves.first)
        #expect(shelf.host.name == "Studio Mac")
        #expect(shelf.offers.map(\.game.name) == ["Harbor Racers", "Lantern Valley"])

        model.searchText = "lantern"
        #expect(model.shelves.first?.offers.map(\.game.name) == ["Lantern Valley"])
        model.searchText = ""
        model.filter = .installed
        #expect(model.shelves.isEmpty)
        model.filter = .all

        let lantern = try #require(shelf.offers.first { $0.game.name == "Lantern Valley" })
        #expect(await model.get(lantern.sources[0].plan) == nil)
        #expect(model.games.map(\.name) == ["Lantern Valley"])
        #expect(model.shelves.first?.offers.map(\.game.name) == ["Harbor Racers"])
        #expect(await services.library.item(lantern.game.title)?.choice?.update == lantern.game.versions.last?.update)
    }

    @Test func theSelectionMovesOnFromTheGamesToAHostsOffers() async throws {
        let model = LibraryModel(services: try await TestWorld.services(.empty, deviceClass: .iPad))
        await model.reload()
        let lantern = try #require(model.shelves.first?.offers.first { $0.game.name == "Lantern Valley" })
        #expect(await model.get(lantern.sources[0].plan) == nil)
        model.moveSelection(.down, columns: 2)
        #expect(model.selectedGame?.name == "Lantern Valley")
        model.moveSelection(.down, columns: 2)
        #expect(model.selectedGame == nil)
        #expect(model.selectedOffer?.game.name == "Harbor Racers")
        model.moveSelection(.up, columns: 2)
        #expect(model.selectedGame?.name == "Lantern Valley")
    }

    @Test func theLastPlayedGameComesFirst() async throws {
        let model = LibraryModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await model.reload()
        #expect(model.shown.map(\.id) == [FakeSamples.lanternValley.title, FakeSamples.harborRacers.title])
    }

    @Test func theInstalledFilterShowsOnlyInstalledGames() async throws {
        let model = LibraryModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await model.reload()
        model.filter = .installed
        #expect(model.shown.map(\.id) == [FakeSamples.lanternValley.title])
    }

    @Test func platformsShowOnceTheLibraryHasGamesOfSeveral() async throws {
        let bare = GamePlatform.unprefixed(id: "kite", name: "Kite") { $0.count == 16 }, gull = GamePlatform(id: "gull", name: "Gull")
        let world = try await FakeScenario.preview(deviceClass: .iPhone)
        let model = LibraryModel(services: TestWorld.services(on: world.device, platforms: try GamePlatforms([bare, gull])))
        await model.reload()
        #expect(model.platforms.isEmpty)
        #expect(model.platformName(of: FakeSamples.lanternValley.title) == nil)

        var other = FakeSamples.harborRacers
        other.title = "GULL-7"
        try await world.device.library.add(other, from: FakeScenario.hostPerson)
        await model.reload()
        #expect(model.platforms.map(\.name) == ["Kite", "Gull"])
        #expect(model.platformName(of: other.title) == "Gull")
        model.platform = gull.id
        #expect(model.shown.map(\.id) == [other.title])
        #expect(model.shelves.isEmpty)

        #expect(await model.remove(other.title) == nil)
        #expect(model.platform == nil)
        #expect(model.shown.count == 2)
    }

    @Test func arrowKeysMoveTheSelectionThroughTheShownGames() async throws {
        let model = LibraryModel(services: try await TestWorld.services(.preview, deviceClass: .iPad))
        await model.reload()
        let (lantern, harbor) = (FakeSamples.lanternValley.title, FakeSamples.harborRacers.title)
        #expect(model.selectedGame == nil)
        model.moveSelection(.right, columns: 2)
        #expect(model.selection == lantern)
        model.moveSelection(.right, columns: 2)
        #expect(model.selection == harbor)
        model.moveSelection(.right, columns: 2)
        #expect(model.selection == harbor)
        model.moveSelection(.up, columns: 1)
        #expect(model.selection == lantern)
        model.filter = .installed
        model.select(harbor)
        #expect(model.selectedGame == nil)
        model.moveSelection(.down, columns: 1)
        #expect(model.selection == lantern)
    }

    @Test func gamesCanBeOrderedByName() async throws {
        let model = LibraryModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await model.reload()
        model.order = .name
        #expect(model.shown.map(\.name) == ["Harbor Racers", "Lantern Valley"])
    }

    @Test func searchKeepsTheSelectedFilterAndOrder() async throws {
        let model = LibraryModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await model.reload()
        model.searchText = "  VALLEY "
        #expect(model.shown.map(\.id) == [FakeSamples.lanternValley.title])
        model.order = .name
        model.searchText = "a"
        #expect(model.shown.map(\.name) == ["Harbor Racers", "Lantern Valley"])
        model.filter = .installed
        model.searchText = "harbor"
        #expect(model.shown.isEmpty)
        model.searchText = " \n"
        #expect(model.shown.map(\.id) == [FakeSamples.lanternValley.title])
    }

    @Test func aGameAddedElsewhereShowsUpWithoutAReload() async throws {
        let world = try await FakeScenario.standard()
        let model = LibraryModel(services: TestWorld.services(on: world.device))
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await world.device.library.add(FakeSamples.harborRacers, from: FakeScenario.hostPerson)
        try await eventually { model.games.contains { $0.id == FakeSamples.harborRacers.title } }
    }

    @Test func aGameGetsItsHostsCoverOnceFetched() async throws {
        let world = try await FakeScenario.standard()
        let model = LibraryModel(services: TestWorld.services(on: world.device))
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await eventually { model.games.first { $0.id == FakeSamples.lanternValley.title }?.cover != nil }
        let cover = try #require(model.games.first { $0.id == FakeSamples.lanternValley.title }?.cover)
        #expect(try Data(contentsOf: cover) == FakeSamples.coverArt(of: FakeSamples.lanternValley))
        #expect(model.games.first { $0.id == FakeSamples.harborRacers.title }?.cover == nil)
    }

    @Test func aGameGetsItsHostsWideArtOnceFetched() async throws {
        let world = try await FakeScenario.standard()
        let model = LibraryModel(services: TestWorld.services(on: world.device))
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await eventually { model.games.first { $0.id == FakeSamples.lanternValley.title }?.banner != nil }
        let banner = try #require(model.games.first { $0.id == FakeSamples.lanternValley.title }?.banner)
        #expect(try Data(contentsOf: banner) == FakeSamples.bannerArt(of: FakeSamples.lanternValley))
        #expect(model.games.first { $0.id == FakeSamples.harborRacers.title }?.banner == nil)
    }

    @Test func aHostThatMovedToANewerEngineOffersUpdatesThePlayerTakes() async throws {
        let scenario = try await FakeScenario.preview(deviceClass: .iPhone)
        let model = LibraryModel(services: TestWorld.services(on: scenario.device))
        await model.reload()
        let installed = model.games.filter(\.isInstalled).map(\.id)
        try #require(!installed.isEmpty)
        #expect(model.updates.isEmpty)

        await scenario.host.moveEngine(to: "engine-2")
        try await scenario.host.publish(to: [FakeScenario.player])
        await model.reload()
        #expect(Set(model.updates.map(\.id)) == Set(installed))
        #expect(model.games.filter(\.hasUpdate).allSatisfy { $0.install.launch.isAvailable || $0.install.blocked != nil })

        await scenario.host.hold(false)
        #expect(await model.updateAll() == nil)
        let updated = { model.games.filter { installed.contains($0.id) }.allSatisfy { $0.install.current?.artifact.engineCommit == "engine-2" && $0.install.preparation == nil } }
        try await eventually {
            await model.reload()
            return updated()
        }
        #expect(model.updates.isEmpty)
    }

    @Test func anUpdateKeepsItsPlaceInTheListWhileItIsPrepared() async throws {
        let scenario = try await FakeScenario.preview(deviceClass: .iPhone)
        let app = AppModel(services: TestWorld.services(on: scenario.device))
        await scenario.host.moveEngine(to: "engine-2")
        try await scenario.host.publish(to: [FakeScenario.player])
        await app.library.reload()
        await app.downloads.reload()
        let before = app.downloadsList
        let first = try #require(before.updates.first { if case .waiting = $0.state { true } else { false } })
        let installs = before.installs.map(\.id)
        await scenario.host.hold(true)
        #expect(await app.library.install(first.id) == nil)
        try await eventually {
            await app.library.reload()
            await app.downloads.reload()
            return app.downloads.tasks.contains { $0.id == first.id }
        }
        let after = app.downloadsList
        #expect(after.updates.map(\.id) == before.updates.map(\.id))
        #expect(after.installs.map(\.id) == installs)
        #expect(after.batch.games == before.batch.games - 1)
        guard case .preparing = after.updates.first(where: { $0.id == first.id })?.state else {
            Issue.record("the row doesn't show the preparation")
            return
        }
    }

    @Test func anUpdateThatCouldNotBePreparedWaitsInDownloadsNotAmongTheUpdates() async throws {
        let scenario = try await FakeScenario.preview(deviceClass: .iPhone)
        let model = LibraryModel(services: TestWorld.services(on: scenario.device))
        await model.reload()
        let installed = model.games.filter(\.isInstalled).map(\.id)
        let failing = try #require(installed.first)
        await scenario.host.moveEngine(to: "engine-2")
        try await scenario.host.publish(to: [FakeScenario.player])
        await scenario.host.hold(false)
        await scenario.host.fail(at: "shaders", .buildFailed)
        _ = await model.install(failing)
        try await eventually {
            await model.reload()
            guard let game = model.games.first(where: { $0.id == failing }), case .failed = game.install.preparation else { return false }
            return game.hasUpdate
        }
        #expect(Set(model.updates.map(\.id)) == Set(installed).subtracting([failing]))
    }
}
