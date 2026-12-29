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

    @Test func aDeletedBackupIsGoneWithItsFolderAndTheSaveStays() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let a = try #require(try await phone.play(saving: "harvest A"))
        let b = try #require(try await phone.play(saving: "harvest B"))
        let older = try #require(try await phone.snapshots().first { $0.digest == a.digest })
        #expect(FileManager.default.fileExists(atPath: older.location.path))

        try await phone.saves.deleteSnapshot(older)
        #expect(try await !phone.snapshots().contains { $0.digest == a.digest })
        #expect(try await phone.snapshots().contains { $0.digest == b.digest })
        #expect(!FileManager.default.fileExists(atPath: older.location.path))
        #expect(await phone.fake.engine.localSaveData(of: game.title) == Data("harvest B".utf8))
        let again = await #expect(throws: Reason.self) { try await phone.saves.deleteSnapshot(older) }
        #expect(again?.code == Reason.notFound.code)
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

    @Test func anImportBeforeTheGameIsInstalledKeepsThePlayersAndTheDevicesSaveApart() async throws {
        let phone = try await Station.withoutTheGame(beside: .standard())
        let folder = try OutsideSaves()
        defer { folder.remove() }
        for (kind, data) in [(SaveKind.player, "her cups"), (.device, "the ghosts")] {
            #expect(try await phone.saves.importSave(try folder.found(data, kind), of: game.title, slot: .primary) != nil)
        }
        for (part, data) in [(SavePart.player(.primary), "her cups"), (.device, "the ghosts")] {
            #expect(try await phone.fake.engine.saveReport(of: game.title, part: part, cloud: nil).local?.digest == FakeDigest.of(Data(data.utf8)))
        }
    }

    @Test func aDeviceOnlyGameInstalledLaterElsewhereGoesOnFromTheImport() async throws {
        let scenario = try await FakeScenario.standard()
        let tablet = try await Station.withoutTheGame(beside: scenario)
        let folder = try OutsideSaves()
        defer { folder.remove() }
        let island = Data("the island".utf8)
        #expect(try await tablet.saves.importSave(try folder.found("the island", .player, console: "00112233445566aa"), of: game.title, slot: .primary) != nil)
        #expect(await tablet.saves.policy(of: game.title).consoleUser == "00112233445566aa")

        let phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setSaveKinds([.device], of: game.title)
        let decisions = RecordedDecisions(choosing: nil)
        try await phone.play(decisions)

        #expect(await decisions.questions.isEmpty)
        #expect(try await phone.fake.engine.saveReport(of: game.title, part: .device, cloud: nil).local?.digest == FakeDigest.of(island))
        #expect(await scenario.cloud.stored(game.title, owner: .device(of: FakeScenario.player))?.version.digest == FakeDigest.of(island))
        try await phone.play(decisions)
        #expect(await decisions.questions.isEmpty)
        #expect(try await phone.saves.lineage(of: game.title, part: .device).entries.count { $0.origin == .converted } == 1)
    }

    @Test func anImportWaitsWhileTheDevicesSaveCannotBeRead() async throws {
        let scenario = try await FakeScenario.standard()
        let tablet = try await Station.withoutTheGame(beside: scenario)
        let folder = try OutsideSaves()
        defer { folder.remove() }
        #expect(try await tablet.saves.importSave(try folder.found("the island", .player), of: game.title, slot: .primary) != nil)
        await scenario.cloud.damageSave(of: game.title, owner: .device(of: FakeScenario.player))

        let phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setSaveKinds([.device], of: game.title)
        #expect(try await phone.saves.check(game.title, part: .device, expected: nil) == .ask(.cloudDamaged(heads: [], offers: [])))
        #expect(await phone.fake.engine.localSaveData(of: game.title, part: .device) == nil)
    }

    @Test func aDeviceOnlyGameWithItsOwnHistoryIsNotReplacedByAnEarlierImport() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setSaveKinds([.device], of: game.title)
        try await phone.play(saving: "a newer island")
        let tablet = try await Station.withoutTheGame(beside: scenario)
        let folder = try OutsideSaves()
        defer { folder.remove() }
        let old = try folder.found("the old island", .player)
        #expect(try await tablet.saves.importSave(old, of: game.title, slot: .primary) != nil)
        try await phone.play()
        #expect(try await phone.fake.engine.saveReport(of: game.title, part: .device, cloud: nil).local?.digest == FakeDigest.of(Data("a newer island".utf8)))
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

    func found(_ text: String, _ kind: SaveKind, console: String? = nil) throws -> FoundSave {
        let data = Data(text.utf8)
        return FoundSave(title: game.title, source: .nxnative, player: nil, kind: kind, consoleUser: console, digest: FakeDigest.of(data), saved: Date(), bytes: Int64(data.count), folder: try write(data))
    }

    func keep(_ text: String, taken: Date, in station: Station) async throws {
        let data = Data(text.utf8)
        try await station.saves.keepOutsideSave(write(data), of: game.title, part: .player(.primary), digest: FakeDigest.of(data), taken: taken)
    }
}
