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

    @Test func aSaveFromOutsideIsKeptOnceAndCanBeRestored() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let current = try #require(try await phone.play(saving: "harvest A"))
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let old = Data("an older copy from the last launcher".utf8)
        try old.write(to: outside.appendingPathComponent("save"))
        let taken = Date(timeIntervalSince1970: 1_700_000_000)

        try await phone.saves.keepOutsideSave(outside, of: game.title, slot: .primary, digest: FakeDigest.of(old), taken: taken)
        try await phone.saves.keepOutsideSave(outside, of: game.title, slot: .primary, digest: FakeDigest.of(old), taken: taken)
        let kept = await phone.snapshots().filter { $0.digest == FakeDigest.of(old) }
        #expect(kept.count == 1)
        #expect(kept.first?.taken == taken)

        try await phone.saves.restore(try #require(kept.first))
        #expect(await phone.fake.engine.localSaveData(of: game.title) == old)
        #expect(await phone.snapshots().contains { $0.digest == current.digest })
    }
}
