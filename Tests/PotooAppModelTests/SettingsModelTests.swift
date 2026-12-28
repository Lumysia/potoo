import Foundation
import PotooAppModel
import PotooTestWorld
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct SettingsModelTests {
    @Test func changingASettingMarksItInPlaceAndResettingClearsIt() async throws {
        let model = SettingsModel(title: nil, services: try await TestWorld.services(.standard, deviceClass: .iPhone))
        await model.reload()
        let page = try #require(model.page)
        let row = try #require((page.sections + page.more).flatMap(\.rows).first { $0.definition.id == "app.saves.always-ask" })
        #expect(!row.resettable)
        let wasInMore = page.more.flatMap(\.rows).contains { $0.definition.id == row.definition.id }

        await model.set(row, to: .bool(true))
        let list = wasInMore ? model.page?.more : model.page?.sections
        let changed = try #require(list?.flatMap(\.rows).first { $0.definition.id == row.definition.id })
        #expect(changed.resolved.value == .bool(true))
        #expect(changed.resettable)

        await model.reset(changed)
        let reset = try #require((model.page.map { $0.sections + $0.more } ?? []).flatMap(\.rows).first { $0.definition.id == row.definition.id })
        #expect(reset.resolved.value == .bool(false))
    }

    @Test func thePageSaysOnceWhenAChangeWaitsForTheNextSession() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .iPhone)
        let global = SettingsModel(title: nil, services: services)
        await global.reload()
        let immediate = try #require(global.page.map { $0.sections + $0.more }?.flatMap(\.rows).first { $0.definition.effect == .immediately })
        await global.set(immediate, to: .bool(true))
        #expect(global.pendingEffect == nil)

        let game = SettingsModel(title: FakeSamples.lanternValley.title, services: services)
        await game.reload()
        let later = try #require(game.page.map { $0.sections + $0.more }?.flatMap(\.rows).first { $0.definition.effect == .nextSession })
        #expect(game.pendingEffect == nil)
        await game.set(later, to: later.resolved.value)
        #expect(game.failure == nil)
        #expect(game.pendingEffect == .nextSession)
    }

    @Test func aChoiceForThisKindOfDeviceIsChangedWhereItIs() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .iPhone)
        let id: SettingID = "app.saves.always-ask"
        try await services.settings.set(id, to: .bool(true), layer: .deviceClass, for: nil)
        let model = SettingsModel(title: nil, services: services)
        await model.reload()
        let row = try #require(model.page.map { $0.sections + $0.more }?.flatMap(\.rows).first { $0.definition.id == id })
        #expect(row.resolved == ResolvedSetting(value: .bool(true), layer: .deviceClass))

        await model.set(row, to: .bool(false))
        #expect(await services.settings.value(of: id, for: nil)?.value == .bool(false))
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
        let other = try #require(URL(string: "https://relay-d.example.net"))
        #expect(model.result(of: other, for: .relays) == nil)
        #expect(!(await model.add(other, to: .relays)))
        #expect(!(await model.add(url, to: .nostrRelays)))
        #expect(model.servers[.relays]?.count == 2)
        #expect(model.result(of: url, for: .relays) != nil)
        #expect(await model.add(url, to: .relays))
        #expect(model.servers[.relays]?.count == 3)
        #expect(model.result(of: url, for: .relays) == nil)
    }

    @Test(arguments: [[], [.cheats], [.amiibo], [.cheats, .amiibo]] as [Set<Capability>])
    func aGameOffersOnlyWhatItsEngineCanDoAndItsDetailsNameTheRest(_ capabilities: Set<Capability>) async throws {
        let device = try await FakeScenario.standard().device, title = FakeSamples.lanternValley.title
        await device.engine.setCapabilities(capabilities)
        let services = TestWorld.services(on: device)
        let model = SettingsModel(title: title, services: services)
        #expect(model.cheats == nil && model.amiibo == nil)
        let following = Task { await model.followSession() }
        defer { following.cancel() }
        try await eventually { (model.cheats != nil) == capabilities.contains(.cheats) && (model.amiibo != nil) == capabilities.contains(.amiibo) }

        let details = InstallOptionsModel(title: title, services: services)
        await details.load()
        #expect(details.unavailable == [.cheats, .amiibo].filter { !capabilities.contains($0) })
    }
}
