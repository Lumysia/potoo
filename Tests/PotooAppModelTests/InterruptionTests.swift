import Foundation
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing
@testable import PotooAppModel

@Suite(.timeLimit(.minutes(1)))
struct InterruptionTests {
    static let ines = Player(id: "ines", name: "Ines", avatar: PlayerAvatar(animal: "cat", color: "blue"), added: Date(timeIntervalSince1970: 1))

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

    @Test func onlyWorkOnThisDeviceIsCutOff() {
        let moving = TransferProgress(toDownload: 2)
        var waiting = moving
        waiting.waiting = TransferWait(.source, since: Date(timeIntervalSince1970: 1))
        #expect(InstallState.Preparation.downloading(moving).isMoving)
        #expect(InstallState.Preparation.placing.isMoving)
        #expect(!InstallState.Preparation.downloading(waiting).isMoving, "its host is off")
        #expect(!InstallState.Preparation.building(nil).isMoving, "a host builds it")
        #expect(!InstallState.Preparation.downloadable.isMoving)
        #expect(!InstallState.Preparation.failed(.unexpected).isMoving)
    }
}
