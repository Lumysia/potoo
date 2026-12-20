import struct BurrowCore.LatestRecords
import struct BurrowCore.PeerDevice
import BurrowFake
import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooSaves

@Suite struct PolicyTests {
    @MainActor @Test func aConsoleUserReachesTheLaunchAndSyncsToTheOtherDevice() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let mac = try await Station.mac(beside: scenario)
        await #expect(throws: Reason.malformed) { try await phone.saves.setPolicy(SavePolicy(title: game.title, consoleUser: "island", chosen: Date())) }

        let burrow = FakeBurrow(.fresh("Mira"))
        try await burrow.burrow.data.register(DataKinds.all)
        await phone.saves.connect(burrow.burrow.data, as: "phone-peer")
        let chosen = SavePolicy(title: game.title, consoleUser: "00112233aabbccdd", chosen: Date(timeIntervalSince1970: 1_700_000_000))
        try await phone.saves.setPolicy(chosen)
        #expect(try await burrow.burrow.data.values(in: LatestRecords<String, SavePolicy>(SavePolicy.self))[game.title.rawValue] == chosen)

        await mac.saves.connect(burrow.burrow.data, as: "mac-peer")
        #expect(await mac.saves.policy(of: game.title) == chosen)
        let id = try await mac.sessions.start(LaunchRequest(title: game.title), decisions: RecordedDecisions(choosing: .local))
        let session = try #require(await mac.fake.engine.session(id))
        #expect(session.plan.consoleUser == "00112233aabbccdd")
    }
}
