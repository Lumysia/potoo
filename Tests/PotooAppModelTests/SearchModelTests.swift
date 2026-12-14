import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct SearchModelTests {
    @Test func searchFindsGamesByAnyPartOfTheirName() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await app.library.reload()
        #expect(app.search.isEmpty)
        #expect(app.search.games.isEmpty)

        app.search.text = "  VALLEY "
        #expect(app.search.games.map(\.id) == [FakeSamples.lanternValley.title])
        #expect(app.search.people.isEmpty)

        app.search.text = "a"
        #expect(app.search.games.map(\.name) == ["Harbor Racers", "Lantern Valley"])
    }
}
