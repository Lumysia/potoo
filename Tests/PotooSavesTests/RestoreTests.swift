import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooSaves

@Suite struct RestoreTests {
    @Test func restoringKeepsTheSaveItReplaces() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let mac = try await Station.mac(beside: scenario)
        try await phone.play(saving: "first launch")
        let a = try #require(try await phone.play(saving: "harvest A"))
        try await mac.play()
        let b = try #require(try await mac.play(saving: "harvest B"))
        try await phone.play()
        #expect(await phone.fake.engine.localSaveData(of: game.title) == Data("harvest B".utf8))

        let older = try #require(await phone.snapshots().first { $0.digest == a.digest })
        try await phone.saves.restore(older)
        #expect(await phone.fake.engine.localSaveData(of: game.title) == Data("harvest A".utf8))
        let kept = try #require(await phone.snapshots().first { $0.digest == b.digest })
        try await phone.saves.restore(kept)
        #expect(await phone.fake.engine.localSaveData(of: game.title) == Data("harvest B".utf8))
    }
}
