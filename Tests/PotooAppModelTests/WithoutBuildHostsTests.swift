import BurrowCore
import BurrowFake
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing
@testable import PotooAppModel

@MainActor
struct WithoutBuildHostsTests {
    private func app(usesBuildHosts: Bool) async throws -> (AppModel, FakeBurrow) {
        let fake = FakeBurrow(.fresh("Player"))
        var services = TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow))
        services.usesBuildHosts = usesBuildHosts
        return (AppModel(services: services), fake)
    }

    @Test(arguments: [AppRoute.addGame, .addBuildHost(nil)]) func aLinkToWhatThisCopyLacksOpensNothing(_ route: AppRoute) async throws {
        let (with, _) = try await app(usesBuildHosts: true)
        with.open(route)
        #expect(with.presented != nil)

        let (without, fake) = try await app(usesBuildHosts: false)
        without.open(route)
        #expect(without.presented == nil)
        #expect(without.section == .home)
        #expect(without.buildHosts(on: fake.burrow) == nil)
    }

    @Test func theGuidePassesTheHostPage() {
        var facts = GuideFacts()
        facts.isOnline = true
        #expect(!facts.applies(.buildHost) && facts.applies(.sharing))
        facts.usesBuildHosts = true
        #expect(facts.applies(.buildHost))
    }
}
