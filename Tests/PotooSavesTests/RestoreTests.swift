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

    @Test func restoringCleanProgressDoesNotInheritTheDiscardedBranch() async throws {
        let scenario = try await FakeScenario.standard()
        let overlays = SwitchableOverlays()
        let phone = try Station(scenario.device, cloud: scenario.cloud, overlays: overlays)
        try await phone.play(saving: "first launch")
        let a = try #require(try await phone.play(saving: "clean A"))
        await overlays.set([SwitchableOverlays.cheats])
        let b = try #require(try await phone.play(saving: "cheated B"))
        await overlays.set([])

        let clean = try #require(await phone.snapshots().first { $0.digest == a.digest })
        try await phone.saves.restore(clean)
        let restored = try #require(try await phone.lineage().heads.first)
        #expect(restored.digest == a.digest)
        #expect(try await phone.lineage().isClean(restored))
        let c = try #require(try await phone.play(saving: "clean C"))

        let byDigest = Dictionary(await phone.snapshots().map { ($0.digest, $0.clean) }, uniquingKeysWith: { first, _ in first })
        #expect(byDigest[a.digest] == true)
        #expect(byDigest[b.digest] == false)
        #expect(byDigest[c.digest] == true)
    }
}
