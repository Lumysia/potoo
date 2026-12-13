import Foundation
import PotooAppModel
import PotooTestWorld
import PotooFakes
import Testing

@Suite(.timeLimit(.minutes(1)))
struct WorkshopModelTests {
    @Test func aFriendsResourceModIsSubscribedThenEnabledForTheNextLaunch() async throws {
        let model = WorkshopModel(title: FakeSamples.lanternValley.title, services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await model.reload()
        let item = try #require(model.items.first)
        #expect(!model.needsRebuild(item))
        #expect(!item.subscribed)

        await model.subscribe(item)
        #expect(model.failure == nil)
        let subscribed = try #require(model.items.first { $0.entry.id == item.entry.id })
        #expect(subscribed.subscribed)

        await model.setEnabled(true, subscribed)
        #expect(model.failure == nil)
        #expect(model.isEnabled(subscribed))
        await model.setEnabled(false, subscribed)
        #expect(!model.isEnabled(subscribed))
    }
}
