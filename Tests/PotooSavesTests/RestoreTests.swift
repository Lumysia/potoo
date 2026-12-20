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

    @Test func anAdoptedSaveFromOutsideGoesToTheCloudWithoutAPlayAndAnotherDeviceAsksNothing() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let short = try #require(try await phone.play(saving: "a short first run"))
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let old = Data("forty hours from the last launcher".utf8)
        try old.write(to: outside.appendingPathComponent("save"))

        let adopted = try await phone.saves.adoptOutsideSave(outside, of: game.title, slot: .primary, digest: FakeDigest.of(old), taken: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(adopted.digest == FakeDigest.of(old))
        #expect(await phone.fake.engine.localSaveData(of: game.title) == old)
        #expect(await phone.snapshots().contains { $0.digest == short.digest })
        let lineage = try await phone.lineage()
        let converted = try #require(lineage.entries.first { $0.origin == .converted })
        #expect(converted.digest == FakeDigest.of(old))
        #expect(converted.parents == [try #require(lineage.version(of: short.digest)).id])

        _ = try await phone.saves.adoptOutsideSave(outside, of: game.title, slot: .primary, digest: FakeDigest.of(old), taken: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(try await phone.lineage().entries.count == lineage.entries.count)

        #expect(await scenario.cloud.stored(game.title, slot: .primary)?.version.digest == FakeDigest.of(old))

        let mac = try await Station.mac(beside: scenario)
        let elsewhere = RecordedDecisions(choosing: nil)
        try await mac.play(elsewhere)
        #expect(await elsewhere.questions.isEmpty)
        #expect(await mac.fake.engine.localSaveData(of: game.title) == old)

        let decisions = RecordedDecisions(choosing: nil)
        try await phone.play(decisions)
        #expect(await decisions.questions.isEmpty)
        #expect(await scenario.cloud.stored(game.title, slot: .primary)?.version.digest == FakeDigest.of(old))
    }

    @Test func aRestoredSaveWaitsForTheCloudAndGoesWhenItIsBack() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let a = try #require(try await phone.play(saving: "harvest A"))
        try await phone.play(saving: "harvest B")
        let older = try #require(await phone.snapshots().first { $0.digest == a.digest })

        await scenario.cloud.setStatus(.unavailable(.cloudUnavailable))
        try await phone.saves.restore(older)
        await scenario.cloud.setStatus(.available(account: "fake-account"))
        #expect(await scenario.cloud.stored(game.title, slot: .primary)?.data == Data("harvest B".utf8))

        let before = await scenario.cloud.downloaded.count
        await phone.saves.sendWaiting()
        #expect(await scenario.cloud.downloaded.count > before)
        #expect(await scenario.cloud.stored(game.title, slot: .primary)?.data == Data("harvest A".utf8))
    }

    @Test func aForkedHistoryIsNeverSentAndAnotherDevicesNewerSaveIsNeverReplaced() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let mac = try await Station.mac(beside: scenario)
        try await phone.play(saving: "first launch")
        try await mac.play()
        let newer = try #require(try await mac.play(saving: "harvest on the Mac"))
        let older = try #require(await phone.snapshots().first)

        try await phone.saves.restore(older)
        await phone.saves.sendWaiting()
        #expect(await scenario.cloud.stored(game.title, slot: .primary)?.version.digest == newer.digest)
    }
}
