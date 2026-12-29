import Foundation
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing
@testable import PotooAppModel

@Suite(.timeLimit(.minutes(1)))
struct InterruptionTests {
    static let ines = Player(id: "ines", name: "Ines", avatar: PlayerAvatar(animal: "cat", color: "blue"), added: Date(timeIntervalSince1970: 1))

    static func job(_ state: HostJob.State) -> HostJob {
        HostJob(id: "one", kind: .game, state: state, title: TitleID("lantern"), name: "Lantern Valley", platform: .macOS, engine: BuildEngine(engine: "nxnative", commit: "abc1234"), created: Date(timeIntervalSince1970: 1))
    }

    @Test func aGameIsCutOffAndAnIdlePotooIsNot() async throws {
        let device = try await FakeScenario.standard(deviceClass: .mac).device
        let model = PlayersModel(stacks: TestStacks(players: [Self.ines], deviceClass: .mac, services: { _ in await TestWorld.services(on: device) }))
        #expect(await !model.isBusy(), "nothing is open yet")
        await model.start()
        #expect(await !model.isBusy())
        let session = try await device.sessions.start(LaunchRequest(title: FakeSamples.lanternValley.title), decisions: FakeLaunchDecisions())
        #expect(await model.isBusy())
        await device.engine.session(session)?.end(.exited)
        await device.sessions.waitUntilSettled(session)
        #expect(await !model.isBusy())
    }

    @Test(arguments: [(HostJob.State.queued, true), (.running, true), (.built, false), (.failed, false), (.cancelled, false)])
    func aBuildOfThisMacIsCutOffWhileItIsOpen(state: HostJob.State, busy: Bool) async throws {
        let host = FakeThisMacHost()
        let model = PlayersModel(stacks: TestStacks(players: [Self.ines], deviceClass: .mac, adjusting: { $0.thisMac = host }))
        await model.start()
        try await host.turnOn()
        await host.report(HostActivity(jobs: [Self.job(state)]))
        #expect(await model.isBusy() == busy)
    }

    @Test func aBuildThatWaitsForItsOwnerHoldsNothingUp() async throws {
        let host = FakeThisMacHost()
        let model = PlayersModel(stacks: TestStacks(players: [Self.ines], deviceClass: .mac, adjusting: { $0.thisMac = host }))
        await model.start()
        try await host.turnOn()
        await host.report(HostActivity(jobs: [Self.job(.queued)], paused: .unexpected))
        #expect(await !model.isBusy())
    }
}
