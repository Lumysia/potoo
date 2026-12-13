import Foundation
import PotooAppModel
import PotooInterface
import Testing

struct AppRouteTests {
    @Test(arguments: AppSection.allCases)
    func everySectionRoundTripsThroughItsLink(_ section: AppSection) throws {
        let route = AppRoute.section(section)
        #expect(try AppRoute(url: route.url) == route)
    }

    @Test(arguments: ["https://library", "potoo://nowhere", "potoo://library/extra", "potoo:library"])
    func linksThatNameNothingAreRefused(_ link: String) throws {
        let url = try #require(URL(string: link))
        #expect(throws: Reason.malformed) { try AppRoute(url: url) }
    }
}
