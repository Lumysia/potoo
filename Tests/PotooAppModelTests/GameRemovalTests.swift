import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct GameRemovalTests {
    let lantern = FakeSamples.lanternValley
    let racers = FakeSamples.harborRacers

    @Test func removingAGameFreesItsInstallAndTakesItOutOfTheLibrary() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .iPhone)
        let model = LibraryModel(services: services)
        await model.reload()
        #expect(model.games.first { $0.id == lantern.title }?.isInstalled == true)
        #expect(!model.shelves.flatMap(\.offers).contains { $0.game.title == lantern.title })

        #expect(await model.remove(lantern.title) == nil)
        #expect(!model.games.contains { $0.id == lantern.title })
        #expect(await services.library.item(lantern.title) == nil)
        #expect(await services.installer.state(of: lantern.title).current == nil)
        #expect(model.shelves.flatMap(\.offers).contains { $0.game.title == lantern.title })
        #expect(await model.remove(lantern.title) == nil)
    }

    @Test func aRunningGameIsNotRemoved() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .iPhone)
        let model = LibraryModel(services: services)
        _ = try await services.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())

        #expect(await model.remove(lantern.title) == .gameRunning)
        #expect(await services.library.item(lantern.title) != nil)
        #expect(await services.installer.state(of: lantern.title).current != nil)
        #expect(await model.remove(racers.title) != .gameRunning)
    }

    @Test func aDownloadInFlightStopsWhenItsGameIsRemoved() async throws {
        let services = try await TestWorld.services(.preview, deviceClass: .iPhone)
        let model = LibraryModel(services: services)
        let downloads = DownloadsModel(services: services)
        await downloads.reload()
        #expect(downloads.tasks.map(\.name) == ["Harbor Racers"])

        #expect(await model.remove(racers.title) == nil)
        await downloads.reload()
        #expect(downloads.tasks.isEmpty)
        #expect(await services.library.item(racers.title) == nil)
    }

    @Test func aGameKeepsItsCollectionsWhenItIsAddedAgain() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .iPhone)
        let model = LibraryModel(services: services)
        try await services.library.setMember(lantern.title, of: CollectionMembership.favorites, true)
        #expect(await model.remove(lantern.title) == nil)
        try await services.library.add(lantern, from: FakeScenario.hostPerson)
        #expect(await services.library.item(lantern.title)?.isFavorite == true)
    }

    @Test func removingAGameClosesThePagesAboutIt() async throws {
        let app = AppModel(services: try await TestWorld.services(.standard, deviceClass: .iPhone))
        app.paths[.library] = [.game(lantern.title), .gameSettings(lantern.title, pane: .storage)]
        app.paths[.home] = [.game(racers.title), .gameSettings(lantern.title)]
        app.present(.gameSettings(GameSettingsRequest(title: lantern.title, pane: .storage)))

        #expect(await app.remove(lantern.title) == nil)
        #expect(app.paths[.library] == [])
        #expect(app.paths[.home] == [.game(racers.title)])
        #expect(app.presented == nil)
    }

    @Test func aRefusedRemovalLeavesItsPagesOpen() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .iPhone)
        let app = AppModel(services: services)
        _ = try await services.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        app.paths[.library] = [.game(lantern.title)]

        #expect(await app.remove(lantern.title) == .gameRunning)
        #expect(app.paths[.library] == [.game(lantern.title)])
    }
}
