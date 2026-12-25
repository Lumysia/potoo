import Foundation
import PotooAppModel
import PotooTestWorld
import PotooFakes
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct ModsModelTests {
    @Test func aFriendsResourceModIsSubscribedThenEnabledForTheNextLaunch() async throws {
        let model = ModsModel(title: FakeSamples.lanternValley.title, services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await model.reload()
        let item = try #require(model.items.first)
        #expect(!model.needsRebuild(item))
        #expect(!item.onDevice)

        await model.subscribe(item)
        #expect(model.failure == nil)
        let subscribed = try #require(model.items.first { $0.entry.id == item.entry.id })
        #expect(subscribed.onDevice)

        await model.setEnabled(true, subscribed)
        #expect(model.failure == nil)
        #expect(model.isEnabled(subscribed))
        await model.setEnabled(false, subscribed)
        #expect(!model.isEnabled(subscribed))
    }

    @Test func onlyTheModsAnEngineCanUseAreOffered() async throws {
        var services = try await TestWorld.services(.preview, deviceClass: .iPhone)
        let runtime = try #require(services.engines.all.first).runtime
        services.engines = try EngineRegistry([EngineDescriptor(id: "ports", name: "Ports", runtime: runtime, mods: []), EngineDescriptor(id: "full", name: "Full", runtime: runtime)])
        let model = ModsModel(title: FakeSamples.lanternValley.title, services: services)
        await model.reload()
        await model.subscribe(try #require(model.items.first))
        #expect(model.applied(by: "full").count == 1)
        #expect(model.applied(by: nil).count == 1)
        #expect(model.applied(by: "ports").isEmpty)
    }
}
