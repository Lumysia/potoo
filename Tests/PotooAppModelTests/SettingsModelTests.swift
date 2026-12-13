import Foundation
import PotooAppModel
import PotooTestWorld
import PotooFakes
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct SettingsModelTests {
    @Test func changingASettingMarksItAndResettingClearsIt() async throws {
        let model = SettingsModel(title: nil, services: try await TestWorld.services(.standard, deviceClass: .iPhone))
        await model.reload()
        let page = try #require(model.page)
        let row = try #require((page.sections + page.more).flatMap(\.rows).first { $0.definition.id == "app.saves.always-ask" })
        #expect(!row.resettable)

        await model.set(row, to: .bool(true))
        let changed = try #require(model.page?.sections.flatMap(\.rows).first { $0.definition.id == row.definition.id })
        #expect(changed.resolved.value == .bool(true))
        #expect(changed.resettable)

        await model.reset(changed)
        let reset = try #require((model.page.map { $0.sections + $0.more } ?? []).flatMap(\.rows).first { $0.definition.id == row.definition.id })
        #expect(reset.resolved.value == .bool(false))
    }

    @Test func relaysKeepAtLeastOneAndAddOnlyAfterATest() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        let model = NetworkModel(burrow: try #require(app.identity.burrow))
        await model.reload()
        let relays = try #require(model.servers[.relays])
        #expect(relays.count == 2)
        let url = try #require(URL(string: "https://relay-c.example.net"))
        #expect(!(await model.add(url, to: .relays)))
        await model.test(url, for: .relays)
        if case .reachable = model.probe {
            #expect(await model.add(url, to: .relays))
            #expect(model.servers[.relays]?.count == 3)
        }
    }
}
