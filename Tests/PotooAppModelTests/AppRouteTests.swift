import BurrowCore
import Foundation
import PotooAppModel
import PotooFakes
import PotooTestWorld
import PotooInterface
import Testing

struct AppRouteTests {
    @Test(arguments: AppSection.allCases)
    func everySectionRoundTripsThroughItsLink(_ section: AppSection) throws {
        let route = AppRoute.section(section)
        #expect(try AppRoute(url: route.url) == route)
    }

    @Test(arguments: [AppRoute.me, .game("0100f00d00010000"), .downloads, .buildHosts, .addFriend(nil), .addFriend(FriendCode("7QXM4KD2HN9RWC3T")), .addBuildHost(nil), .addBuildHost(FriendCode("7QXM4KD2HN9RWC3T")), .newMoment, .bell, .devices, .play("0100f00d00010000"), .friend("abcdefgh"), .chat("abcdefgh"), .groupChat("abcdefgh"), .room("room-1"), .moment(MomentID(String(repeating: "0", count: 52))!)])
    func everyDestinationRoundTripsThroughItsLink(_ route: AppRoute) throws {
        #expect(try AppRoute(url: route.url) == route)
    }

    @Test func openingAGameLinkShowsItsDetailInTheLibrary() async throws {
        let model = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPad))
        model.open(try #require(URL(string: "potoo://game/0100f00d00010000")))
        #expect(model.section == .library)
        #expect(model.paths[.library] == [.game("0100f00d00010000")])
    }

    @Test func meOpensOverWhateverSectionIsShown() async throws {
        let model = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        #expect(model.section == .home)
        model.open(.section(.activity))
        model.open(try #require(URL(string: "potoo://me")))
        #expect(model.presented == .me)
        #expect(model.section == .activity)
    }

    @Test func downloadsOpenInTheLibraryAloneOverItsFirstPage() async throws {
        let model = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPad))
        model.open(.game("0100f00d00010000"))
        model.open(.downloads)
        #expect(model.section == .library)
        #expect(model.presented == .downloads(.library))
        #expect(model.paths[.library] == [])
    }

    @Test func aGameOpenedFromASectionStaysInThatSection() async throws {
        let model = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        model.push(.game("0100f00d00010000"))
        #expect(model.paths[.home] == [.game("0100f00d00010000")])
        model.push(.gameSettings("0100f00d00010000"))
        #expect(model.paths[.home] == [.game("0100f00d00010000"), .gameSettings("0100f00d00010000")])
        #expect(model.paths[.library] == nil)
    }

    @Test func aGamesSettingsPageOpensAtTheAskedPart() async throws {
        let model = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        model.push(.game("0100f00d00010000"))
        model.push(.gameSettings("0100f00d00010000", pane: .saves))
        #expect(model.paths[.home]?.last == .gameSettings("0100f00d00010000", pane: .saves))
        #expect(model.paths[.home]?.last != .gameSettings("0100f00d00010000"))
    }

    @Test func theGameTheMenuActsOnIsTheOpenPageOrElseHomesLeadOrTheLibrarysSelection() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPad))
        await app.library.reload()
        let (lantern, harbor) = (FakeSamples.lanternValley.title, FakeSamples.harborRacers.title)
        #expect(app.currentGame == nil)
        app.featured = harbor
        #expect(app.currentGame?.id == harbor)
        app.library.select(lantern)
        #expect(app.currentGame?.id == harbor)
        app.open(.section(.library))
        #expect(app.currentGame?.id == lantern)
        app.push(.game(harbor))
        #expect(app.currentGame?.id == harbor)
        app.paths[.library] = []
        app.open(.section(.activity))
        #expect(app.currentGame == nil)
    }

    @Test(arguments: ["https://library", "potoo://game", "potoo://downloads/now", "potoo://nowhere", "potoo://library/extra", "potoo:library"])
    func linksThatNameNothingAreRefused(_ link: String) throws {
        let url = try #require(URL(string: link))
        #expect(throws: Reason.malformed) { try AppRoute(url: url) }
    }
}
