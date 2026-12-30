import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct AppPresentationTests {
    let lantern = FakeSamples.lanternValley

    @Test func whatOpensNextTakesThePlaceOfWhatWasOpen() async throws {
        let app = AppModel(services: try await TestWorld.services(.standard, deviceClass: .iPhone))
        app.open(.me)
        app.open(.downloads)
        #expect(app.presented == .downloads(.library))
        app.dismiss(.me)
        #expect(app.presented == .downloads(.library))
        app.dismiss(.downloads(.library))
        #expect(app.presented == nil)
    }

    @Test func thePlayPanelGoesOverAPageAndGivesItBack() async throws {
        let scenario = try await FakeScenario.standard()
        let app = AppModel(services: TestWorld.services(on: scenario.device))
        app.open(.me)
        await app.play.play(lantern.title)
        let panel = try #require(app.play.panel)
        #expect(app.presented == .play(panel))
        app.dismiss(.play(panel))
        #expect(app.play.panel == nil)
        #expect(app.presented == .me)
    }

    @Test func aPersonsPageMakesWayForTheGameItsPlayerIsInvitedTo() async throws {
        let scenario = try await FakeScenario.standard()
        let app = AppModel(services: TestWorld.services(on: scenario.device))
        app.present(.profile(FakeScenario.friend))
        await app.playTogether(lantern.title, inviting: .person(FakeScenario.friend))
        #expect(app.play.invitee == .person(FakeScenario.friend))
        let panel = try #require(app.play.panel)
        #expect(app.presented == .play(panel))
        app.play.closePanel()
        #expect(app.presented == nil)
    }

    @Test func aGameToPlayTogetherIsChosenOnAPageThatMakesWayForThePlayPanel() async throws {
        let scenario = try await FakeScenario.standard()
        let app = AppModel(services: TestWorld.services(on: scenario.device))
        await app.library.reload()
        let games = await app.gamesToPlayTogether()
        let listed = games.recent + games.others
        #expect(Set(listed.map(\.id)) == Set(await app.play.playableTogether(app.library.games).map(\.id)))
        #expect(listed.contains { $0.id == lantern.title } && Set(listed.map(\.id)).count == listed.count)
        #expect(games.recent.allSatisfy { $0.lastPlayed != nil })
        app.present(.playTogether(.person(FakeScenario.friend)))
        await app.playTogether(lantern.title, inviting: .person(FakeScenario.friend))
        #expect(app.presented == app.play.panel.map(AppPresentation.play))
        app.play.closePanel()
        #expect(app.presented == nil)
    }

    @Test func meShowsAnIdentitysSetupItselfAndEveryOtherPageGivesWay() async throws {
        let app = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        try #require(!app.identity.isOnline)
        app.present(.downloads(.home))
        app.identity.begin()
        #expect(app.presented == .identity)
        app.dismiss(.identity)
        #expect(app.identity.step == nil)
        #expect(app.presented == .downloads(.home))
        app.open(.me)
        app.identity.begin()
        #expect(app.presented == .me)
    }

    @Test func downloadsStayInTheBarWhileAGameWaitsForAnUpdateOrItsListIsOpen() async throws {
        let scenario = try await FakeScenario.standard(deviceClass: .iPhone)
        let app = AppModel(services: TestWorld.services(on: scenario.device))
        await app.library.reload()
        await app.downloads.reload()
        try #require(app.downloads.tasks.isEmpty)
        #expect(!app.showsDownloads(in: .home))
        app.present(.downloads(.home))
        #expect(app.showsDownloads(in: .home))
        #expect(!app.showsDownloads(in: .library))
        app.dismiss(.downloads(.home))
        await scenario.host.moveEngine(to: "engine-2")
        try await scenario.host.publish(to: [FakeScenario.player])
        try await eventually {
            await app.library.reload()
            return !app.library.updates.isEmpty
        }
        #expect(app.showsDownloads(in: .home))
        #expect(app.showsDownloads(in: .library))
    }
}
