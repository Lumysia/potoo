import Foundation
import PotooAppModel
import PotooTestWorld
import PotooInterface
import Testing

struct AppRouteTests {
    @Test(arguments: AppSection.allCases)
    func everySectionRoundTripsThroughItsLink(_ section: AppSection) throws {
        let route = AppRoute.section(section)
        #expect(try AppRoute(url: route.url) == route)
    }

    @Test(arguments: [AppRoute.me, .game("0100f00d00010000"), .downloads, .addGame, .play("0100f00d00010000"), .friend("abcdefgh"), .chat("abcdefgh")])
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
        model.open(.section(.moments))
        model.open(try #require(URL(string: "potoo://me")))
        #expect(model.isShowingMe)
        #expect(model.section == .moments)
    }

    @Test func aGameOpenedFromASectionStaysInThatSection() async throws {
        let model = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        model.push(.game("0100f00d00010000"))
        #expect(model.paths[.home] == [.game("0100f00d00010000")])
        model.push(.gameSettings("0100f00d00010000"))
        #expect(model.paths[.home] == [.game("0100f00d00010000"), .gameSettings("0100f00d00010000")])
        #expect(model.paths[.library] == nil)
    }

    @Test(arguments: ["https://library", "potoo://game", "potoo://downloads/now", "potoo://nowhere", "potoo://library/extra", "potoo:library"])
    func linksThatNameNothingAreRefused(_ link: String) throws {
        let url = try #require(URL(string: link))
        #expect(throws: Reason.malformed) { try AppRoute(url: url) }
    }
}
