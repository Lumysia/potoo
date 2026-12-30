import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing
@testable import PotooAppModel

@Suite(.timeLimit(.minutes(1)))
struct PermissionsModelTests {
    @Test func thePageShowsWhateverWasDeclaredAndAsksNothingByItself() async {
        let fresh = FakePermission(), refused = FakePermission(.denied), useless = FakePermission(.unavailable)
        let model = PermissionsModel([fresh.permission("A"), refused.permission("B"), useless.permission("C"), refused.permission("B")])
        #expect(model.shown.isEmpty, "a row that turns out not to apply never shows")
        await model.reload()
        #expect(model.shown.map(\.id) == ["A", "B"])
        #expect(model.state(of: "A") == .notAsked)
        #expect(model.state(of: "B") == .denied)
        #expect(await fresh.asks == 0)
    }

    @Test func askingShowsTheAnswer() async {
        let first = FakePermission(), second = FakePermission()
        await second.willAnswer(.denied)
        let model = PermissionsModel([first.permission("A"), second.permission("B")])
        await model.reload()
        await model.ask(for: "A")
        await model.ask(for: "B")
        #expect(model.state(of: "A") == .allowed)
        #expect(model.state(of: "B") == .denied)
        #expect(await [first.asks, second.asks] == [1, 1])
    }

    @Test func aChangeInTheSystemsSettingsShowsWhileThePageIsOpen() async throws {
        let camera = FakePermission(.denied), microphone = FakePermission(.allowed), network = FakePermission(.denied)
        let model = PermissionsModel([camera.permission("A"), microphone.permission("B"), network.permission("C", isTriedOut: true)])
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await eventually { model.state(of: "A") == .denied && model.state(of: "B") == .allowed }
        await camera.change(to: .allowed)
        await microphone.change(to: .denied)
        try await eventually { model.state(of: "A") == .allowed && model.state(of: "B") == .denied }
        #expect(await network.reads == 1, "what has to be tried out is read once")
        await network.change(to: .allowed)
        await model.reload(only: "C")
        #expect(model.state(of: "C") == .allowed)
        #expect(await network.asks == 0, "checking again asks nothing")
    }

    @Test func theSwitchesAndThePageShareOneAnswerAboutNotifications() async throws {
        let device = try await FakeScenario.preview(deviceClass: .iPhone).device
        let app = AppModel(services: TestWorld.services(on: device))
        let page = app.permissions, switches = app.notifications()
        await page.reload()
        #expect(page.state(of: .notifications) == .notAsked)
        await page.ask(for: .notifications)
        await switches.reload()
        #expect(page.state(of: .notifications) == .allowed && switches.permission == .allowed)
    }
}
