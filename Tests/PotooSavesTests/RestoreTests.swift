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

        let older = try #require(try await phone.snapshots().first { $0.digest == a.digest })
        try await phone.saves.restore(older)
        #expect(await phone.fake.engine.localSaveData(of: game.title) == Data("harvest A".utf8))
        let kept = try #require(try await phone.snapshots().first { $0.digest == b.digest })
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

        try await phone.saves.keepOutsideSave(outside, of: game.title, part: .player(.primary), digest: FakeDigest.of(old), taken: taken)
        try await phone.saves.keepOutsideSave(outside, of: game.title, part: .player(.primary), digest: FakeDigest.of(old), taken: taken)
        let kept = try await phone.snapshots().filter { $0.digest == FakeDigest.of(old) }
        #expect(kept.count == 1)
        #expect(kept.first?.taken == taken)

        try await phone.saves.restore(try #require(kept.first))
        #expect(await phone.fake.engine.localSaveData(of: game.title) == old)
        #expect(try await phone.snapshots().contains { $0.digest == current.digest })
    }

    @Test func anImportedSaveFromOutsideGoesToTheCloudWithoutAPlayAndAnotherDeviceAsksNothing() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let short = try #require(try await phone.play(saving: "a short first run"))
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let old = Data("forty hours from the last launcher".utf8)
        try old.write(to: outside.appendingPathComponent("save"))

        let found = try #require(try await phone.saves.findSaves(in: outside, of: game.title).first)
        #expect(found.title == game.title)
        let adopted = try #require(try await phone.saves.importSave(found, of: game.title, slot: .primary))
        #expect(adopted.digest == FakeDigest.of(old))
        #expect(await phone.fake.engine.localSaveData(of: game.title) == old)
        #expect(try await phone.snapshots().contains { $0.digest == short.digest })
        let lineage = try await phone.lineage()
        let converted = try #require(lineage.entries.first { $0.origin == .converted })
        #expect(converted.digest == FakeDigest.of(old))
        #expect(converted.parents == [try #require(lineage.version(of: short.digest)).id])

        let again = try #require(try await phone.saves.findSaves(in: outside, of: game.title).first)
        #expect(try await phone.saves.importSave(again, of: game.title, slot: .primary) == nil)
        #expect(try await phone.lineage().entries.count == lineage.entries.count)

        #expect(await scenario.cloud.stored(game.title, owner: .person(FakeScenario.player))?.version.digest == FakeDigest.of(old))

        let mac = try await Station.mac(beside: scenario)
        let elsewhere = RecordedDecisions(choosing: nil)
        try await mac.play(elsewhere)
        #expect(await elsewhere.questions.isEmpty)
        #expect(await mac.fake.engine.localSaveData(of: game.title) == old)

        let decisions = RecordedDecisions(choosing: nil)
        try await phone.play(decisions)
        #expect(await decisions.questions.isEmpty)
        #expect(await scenario.cloud.stored(game.title, owner: .person(FakeScenario.player))?.version.digest == FakeDigest.of(old))
    }

    @Test func theOldestKeptSaveCanBeRestoredWhenTheListIsFull() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let mac = try await Station.mac(beside: scenario)
        try await mac.play(saving: "harvest on the Mac")
        let folder = try OutsideSaves()
        defer { folder.remove() }
        for day in 0..<SavesModule.keptOthers { try await folder.keep("outside \(day)", taken: Date(timeIntervalSince1970: 1_700_000_000 + Double(day)), in: phone) }
        try await phone.play()
        let current = Data("harvest on the Mac".utf8)
        #expect(await phone.fake.engine.localSaveData(of: game.title) == current)
        #expect(try await !phone.snapshots().contains { $0.digest == FakeDigest.of(current) })

        let oldest = try #require(try await phone.snapshots().first { $0.digest == FakeDigest.of(Data("outside 0".utf8)) })
        try await phone.saves.restore(oldest)
        #expect(await phone.fake.engine.localSaveData(of: game.title) == Data("outside 0".utf8))
        let kept = try await phone.snapshots()
        #expect(kept.contains { $0.digest == FakeDigest.of(current) })
        #expect(kept.count == SavesModule.keptOthers)
    }

    @Test func anOldSaveCanBeImportedWhenTheListIsFull() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let folder = try OutsideSaves()
        defer { folder.remove() }
        for day in 0..<SavesModule.keptOthers { try await folder.keep("outside \(day)", taken: Date(), in: phone) }
        let old = Data("from years ago".utf8)
        let found = FoundSave(title: game.title, source: .files, player: nil, kind: .player, digest: FakeDigest.of(old), saved: Date(timeIntervalSince1970: 1_500_000_000), bytes: Int64(old.count), folder: try folder.write(old))
        #expect(try await phone.saves.importSave(found, of: game.title, slot: .primary)?.digest == found.digest)
        #expect(await phone.fake.engine.localSaveData(of: game.title) == old)
        #expect(try await phone.snapshots().contains { $0.digest == found.digest })
    }

    @Test func aRestoredSaveWaitsForTheCloudAndGoesWhenItIsBack() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let a = try #require(try await phone.play(saving: "harvest A"))
        try await phone.play(saving: "harvest B")
        let older = try #require(try await phone.snapshots().first { $0.digest == a.digest })

        await scenario.cloud.setStatus(.unavailable(.cloudUnavailable))
        try await phone.saves.restore(older)
        await scenario.cloud.setStatus(.available(account: "fake-account"))
        #expect(await scenario.cloud.stored(game.title, owner: .person(FakeScenario.player))?.data == Data("harvest B".utf8))

        let before = await scenario.cloud.downloaded.count
        await phone.saves.sendWaiting()
        #expect(await scenario.cloud.downloaded.count > before)
        #expect(await scenario.cloud.stored(game.title, owner: .person(FakeScenario.player))?.data == Data("harvest A".utf8))
    }

    @Test func aForkedHistoryIsNeverSentAndAnotherDevicesNewerSaveIsNeverReplaced() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let mac = try await Station.mac(beside: scenario)
        try await phone.play(saving: "first launch")
        try await mac.play()
        let newer = try #require(try await mac.play(saving: "harvest on the Mac"))
        let older = try #require(try await phone.snapshots().first)

        try await phone.saves.restore(older)
        await phone.saves.sendWaiting()
        #expect(await scenario.cloud.stored(game.title, owner: .person(FakeScenario.player))?.version.digest == newer.digest)
    }
}

private struct OutsideSaves {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString)", isDirectory: true)

    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }

    func remove() { try? FileManager.default.removeItem(at: root) }

    func write(_ data: Data) throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent("save"))
        return folder
    }

    func keep(_ text: String, taken: Date, in station: Station) async throws {
        let data = Data(text.utf8)
        try await station.saves.keepOutsideSave(write(data), of: game.title, part: .player(.primary), digest: FakeDigest.of(data), taken: taken)
    }
}
