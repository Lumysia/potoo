import Foundation
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing
@testable import PotooAppModel

@Suite(.timeLimit(.minutes(1)))
struct DataRemovalTests {
    private let ines = PlayersModelTests.ines, noor = PlayersModelTests.noor

    private func host() async throws -> FakeThisMacHost {
        let host = FakeThisMacHost()
        try await host.turnOn()
        await host.keep(HostContents(engines: 3, settings: 2, builds: 5))
        return host
    }

    @Test func removingEverythingTakesTheHostThenTheDataThenQuits() async throws {
        let host = try await host()
        let stacks = TestStacks(players: [ines, noor], deviceClass: .mac, thisMac: host)
        let model = PlayersModel(stacks: stacks)
        await model.start()
        let removal = await model.dataRemoval()
        #expect(removal.host == HostContents(engines: 3, settings: 2, builds: 5) && removal.hasIdentity)
        #expect(removal.total == 21_640_000_010)

        #expect(await model.removeData(for: "test") == nil)
        #expect(await host.removals == [true])
        #expect(await stacks.ownerCheck.asked == 1)
        #expect(await stacks.closeCount == 1)
        #expect(await stacks.restCount == 1)
        #expect(await stacks.forgotten == [noor.id])
        #expect(await stacks.deviceData.erasures == 1)
        #expect(await stacks.deviceData.quits == 1)
        #expect(model.app == nil)
    }

    @Test func aHostThatCannotBeRemovedLeavesEverything() async throws {
        let host = try await host()
        await host.refuse(with: .busy)
        let stacks = TestStacks(players: [ines], deviceClass: .mac, thisMac: host)
        let model = PlayersModel(stacks: stacks)
        await model.start()
        #expect(await model.removeData(for: "test") == .busy)
        #expect(model.active?.id == ines.id)
        #expect(await stacks.deviceData.erasures == 0)
        await host.refuse(with: nil)
        #expect(await model.removeData(for: "test") == nil)
        #expect(await stacks.deviceData.quits == 1)
    }

    @Test func aRunningGameKeepsTheData() async throws {
        let stacks = TestStacks(players: [noor], deviceClass: .mac)
        let model = PlayersModel(stacks: stacks)
        await model.start()
        let device = try #require(await stacks.device(of: noor.id))
        _ = try await device.sessions.start(LaunchRequest(title: FakeSamples.lanternValley.title), decisions: FakeLaunchDecisions())
        #expect(await model.removeData(for: "test") == .gameRunning)
        #expect(await stacks.deviceData.erasures == 0)
    }

    @Test func dataThatCannotBeDeletedIsReportedAndPotooStaysOpen() async throws {
        let stacks = TestStacks(players: [ines], deviceClass: .mac)
        await stacks.deviceData.refuse(with: .unreadableData)
        let model = PlayersModel(stacks: stacks)
        await model.start()
        #expect(await model.removeData(for: "test") == .unreadableData)
        guard case .failed(.unreadableData) = model.phase else {
            Issue.record("expected the failure, got \(model.phase)")
            return
        }
        #expect(await stacks.deviceData.quits == 0)
    }

    @Test func removingTheHostKeepsItsBuildsUnlessAsked() async throws {
        let host = try await host()
        let model = ThisMacHostModel(host: host)
        await model.reload()
        #expect(model.isSetUp)
        await model.measure()
        #expect(model.contents == HostContents(engines: 3, settings: 2, builds: 5))
        #expect(await model.remove(builds: false))
        #expect(await host.removals == [false])
        #expect(!model.isSetUp && !model.isOn)
    }
}
