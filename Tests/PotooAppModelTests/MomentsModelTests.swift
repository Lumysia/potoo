import Foundation
import PotooAppModel
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct MomentsModelTests {
    @Test func likingAndPostingShowInTheFeed() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        try await waitUntil { !model.moments.isEmpty }
        let first = try #require(model.moments.first)
        #expect(!model.isLiked(first))
        await model.toggleLike(first)
        try await waitUntil { model.moments.first.map(model.isLiked) == true }

        #expect(await model.post("  Anyone up for a race tonight?  "))
        try await waitUntil { model.moments.contains { $0.text == "Anyone up for a race tonight?" } }
        #expect(!(await model.post("   ")))
    }
}
