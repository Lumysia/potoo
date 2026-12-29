import Foundation
import GRDB
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing
@testable import PotooSaves

private let mine = SavePart.player(.primary)

@Suite struct BackgroundSendTests {
    private struct Pair {
        let cloud: FakeSaveCloud
        let phone: Station
        let mac: Station

        init() async throws {
            let scenario = try await FakeScenario.standard()
            cloud = scenario.cloud
            phone = try Station(scenario.device, cloud: cloud)
            mac = try await Station.mac(beside: scenario)
            try await phone.play(saving: "harvest 1")
            try await phone.play(saving: "harvest 2")
            try await mac.play()
        }

        func stored() async -> String? {
            await cloud.stored(game.title, owner: .person(FakeScenario.player)).map { String(decoding: $0.data, as: UTF8.self) }
        }

        func text(_ station: Station) async -> String? {
            await station.fake.engine.localSaveData(of: game.title).map { String(decoding: $0, as: UTF8.self) }
        }

        func goBackOnTheMac() async throws {
            await cloud.holdLineage(of: mac.fake.info.id, true)
            try await mac.play(saving: "harvest 1")
            #expect(await stored() == "harvest 1")
        }

        func playOffline(_ text: String) async throws {
            await cloud.setStatus(.unavailable(.offline))
            try await phone.play(RecordedDecisions(choosing: .offline), saving: text)
            await cloud.setStatus(.available(account: "fake-account"))
        }
    }

    private static func entry(_ id: String) -> SaveLineageEntry {
SaveLineageEntry(id: id, title: game.title, part: mine, digest: Digest(id), parents: [], device: "pad", gameBuild: nil, at: Date(timeIntervalSince1970: 1_000), origin: .played)
    }

    @Test(arguments: [SaveChoice.local, .cloud]) func aDeviceThatOpensDoesNotUndoWhatAnotherWentBackTo(choice: SaveChoice) async throws {
        let pair = try await Pair(), phone = pair.phone
        try await pair.goBackOnTheMac()
        await phone.saves.sendWaiting()
        #expect(await pair.stored() == "harvest 1")

        let asked = RecordedDecisions(choosing: choice)
        try await phone.play(asked)
        let questions = await asked.questions
        guard questions.count == 1, case .cloudUnknown(_, let offers) = questions[0] else {
            Issue.record("the launch asks once: \(questions)")
            return
        }
        #expect(offers.map(\.isOlder) == [true, false])
        let taken = choice == .local ? "harvest 2" : "harvest 1", replaced = choice == .local ? "harvest 1" : "harvest 2"
        #expect(await pair.text(phone) == taken)
        #expect(try await phone.snapshots().contains { $0.digest == FakeDigest.of(replaced) })
        await phone.saves.sendWaiting()
        #expect(await pair.stored() == taken)
    }

    @Test func aSavePlayedOfflineIsSentOverTheOneThisDeviceLeftThere() async throws {
        let pair = try await Pair()
        try await pair.playOffline("harvest 3")
        await pair.phone.saves.sendWaiting()
        #expect(await pair.stored() == "harvest 3")
    }

    @Test func aSaveIsNotSentBeforeItsHistory() async throws {
        let pair = try await Pair()
        try await pair.playOffline("harvest 3")
        await pair.cloud.refuseEntries(true)
        await pair.phone.saves.sendWaiting()
        #expect(await pair.stored() == "harvest 2")
        await pair.cloud.refuseEntries(false)
        await pair.phone.saves.sendWaiting()
        #expect(await pair.stored() == "harvest 3")
    }

    @Test func aCloudSaveThatCannotBeReadIsOnlyReplacedByThePlayer() async throws {
        let pair = try await Pair(), phone = pair.phone
        try await pair.playOffline("harvest 3")
        await pair.cloud.damageSave(of: game.title, owner: .person(FakeScenario.player))
        await phone.saves.sendWaiting()
        #expect(await pair.stored() == nil)
        #expect(try await phone.saves.standing(of: game.title, part: mine, expected: nil).isCloudDamaged)

        let asked = RecordedDecisions(choosing: .local)
        try await phone.play(asked, saving: "harvest 4")
        let questions = await asked.questions
        guard questions.count == 1, case .cloudDamaged(_, let offers) = questions[0] else {
            Issue.record("the launch asks once: \(questions)")
            return
        }
        #expect(offers.map(\.choice) == [.local])
        #expect(await pair.stored() == "harvest 4")
        guard case .ready(let decision) = try await pair.mac.saves.check(game.title, part: mine, expected: nil) else {
            Issue.record("the other device takes the save that came in its place")
            return
        }
        #expect(decision.choice == .cloud)
    }

    @Test(arguments: [true, false]) func whatWentToOnePersonsHistoryStaysOutOfAnothers(isDamaged: Bool) async throws {
        let pair = try await Pair(), other: PersonRef = "noor"
        var noor = Station.mira
        noor.person = other
        try await pair.cloud.append(Self.entry("theirs"), owner: .person(other), by: "pad")
        if isDamaged { await pair.cloud.damageHistory(of: game.title, by: pair.phone.fake.info.id) }
        let phone = try pair.phone.linked(to: noor)
        _ = try await phone.saves.check(game.title, part: mine, expected: nil)
        #expect(try await pair.cloud.lineage(of: game.title, owner: .person(other), as: mine).entries.map(\.id) == ["theirs"])
    }

    @Test func whatOnePersonsHistoryStillWaitsForStaysOutOfAnothers() async throws {
        let pair = try await Pair(), other: PersonRef = "noor", device = pair.phone.fake.info.id
        var noor = Station.mira
        noor.person = other
        let first = Set(try await pair.phone.lineage().entries.map(\.id))
        await pair.cloud.loseHistory(of: game.title, by: device)
        await pair.cloud.refuseEntries(true)
        _ = try await pair.phone.saves.check(game.title, part: mine, expected: nil)
        #expect(try await pair.phone.deviceDatabase.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM saves_lineage WHERE appended = 0") } != 0)
        await pair.cloud.refuseEntries(false)
        let phone = try pair.phone.linked(to: noor)
        await phone.saves.sendWaiting()
        #expect(await pair.cloud.stored(game.title, owner: .person(other)) == nil)
        try await phone.play()
        let theirs = try await pair.cloud.lineage(of: game.title, owner: .person(other), as: mine).entries
        #expect(theirs.map(\.parents) == [[]])
        #expect(first.isDisjoint(with: theirs.map(\.id)))
        try await pair.phone.linked(to: pair.phone.player).saves.appendWaiting()
        #expect(await !pair.cloud.lineageFile(of: device, game.title, owner: .person(try #require(pair.phone.player.person))).isEmpty)
    }

    @Test func aSaveFromOnePersonsHistoryIsNotSentToAnotherInTheBackground() async throws {
        let pair = try await Pair(), other: PersonRef = "noor"
        var noor = Station.mira
        noor.person = other
        let there = try #require(await pair.cloud.stored(game.title, owner: .person(FakeScenario.player)))
        await pair.cloud.serverKeeps(there.data, version: there.version, of: game.title, owner: .person(other))
        try await pair.playOffline("harvest 3")
        await pair.phone.saves.appendWaiting()
        await (try pair.phone.linked(to: noor)).saves.sendWaiting()
        #expect(await pair.cloud.stored(game.title, owner: .person(other))?.version == there.version)
        await pair.phone.saves.sendWaiting()
        #expect(await pair.stored() == "harvest 3")
    }

    @Test func aSaveTakenAlongToAnotherIdentityStartsItsHistory() async throws {
        let scenario = try await FakeScenario.standard(), phone = try Station(scenario.device, cloud: scenario.cloud)
        for save in ["harvest 1", "harvest 2"] { try await phone.play(saving: save) }
        var noor = Station.mira
        noor.person = "noor"
        try await phone.linked(to: noor).play()
        let history = try await scenario.cloud.lineage(of: game.title, owner: .person("noor"), as: mine).entries
        #expect(history.map(\.digest) == [try #require(await scenario.cloud.stored(game.title, owner: .person("noor"))).version.digest])
        #expect(history.map(\.parents) == [[]])

        let fake = try await FakeDevice.make(world: scenario.world, person: FakeScenario.player, deviceClass: .iPad, cloud: scenario.cloud, hosts: [scenario.host])
        try await fake.install(game, like: scenario.device)
        guard case .ready(let decision) = try await Station(fake, cloud: scenario.cloud, player: noor).saves.check(game.title, part: mine, expected: nil) else {
            Issue.record("their other device takes the save without a question")
            return
        }
        #expect(decision.choice == .cloud)
    }

    @Test func whoseHistoryAnEntryWentToIsNotedWhenItIsFoundThere() async throws {
        let pair = try await Pair(), phone = pair.phone, before = try await pair.mac.lineage()
        try await phone.deviceDatabase.write { db in try db.execute(sql: "UPDATE saves_lineage SET person = NULL") }
        await pair.cloud.loseHistory(of: game.title, by: phone.fake.info.id, keeping: 1)
        _ = try await phone.saves.check(game.title, part: mine, expected: nil)
        #expect(try await pair.mac.lineage().entries.count < before.entries.count)
        await pair.cloud.loseHistory(of: game.title, by: phone.fake.info.id)
        _ = try await phone.saves.check(game.title, part: mine, expected: nil)
        #expect(try await phone.deviceDatabase.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM saves_lineage WHERE person IS NOT NULL") } == 1)
        #expect(try await pair.mac.lineage().entries.filter { $0.device == phone.fake.info.id }.count == 1)
    }

    @Test(arguments: [0, 1]) func aDeviceAddsWhatItsPartOfTheHistoryLost(kept: Int) async throws {
        let pair = try await Pair(), before = try await pair.mac.lineage()
        await pair.cloud.loseHistory(of: game.title, by: pair.phone.fake.info.id, keeping: kept)
        #expect(try await pair.mac.lineage().entries.count < before.entries.count)
        guard case .ready = try await pair.phone.saves.check(game.title, part: mine, expected: nil) else {
            Issue.record("the phone has its own part of the history")
            return
        }
        #expect(try await Set(pair.mac.lineage().entries) == Set(before.entries))
    }

    @Test func aSavePlayedOfflineIsNotSentOverWhatAnotherWentBackTo() async throws {
        let pair = try await Pair()
        try await pair.playOffline("harvest 3")
        try await pair.goBackOnTheMac()
        await pair.phone.saves.sendWaiting()
        #expect(await pair.stored() == "harvest 1")
        await pair.cloud.holdLineage(of: pair.mac.fake.info.id, false)
        guard case .ask(.fork) = try await pair.phone.saves.check(game.title, part: mine, expected: nil) else {
            Issue.record("both devices went on, so the player chooses")
            return
        }
    }

    @Test func aConnectionLostHalfwayIsNotTakenForAHistoryWithoutOtherDevices() async throws {
        let pair = try await Pair(), cloud = pair.cloud, phone = pair.phone
        await cloud.setStatus(.unavailable(.offline))
        for (station, text) in [(phone, "harvest 3"), (pair.mac, "mac harvest 3")] { try await station.play(RecordedDecisions(choosing: .offline), saving: text) }
        await cloud.setStatus(.available(account: "fake-account"))
        _ = try await pair.mac.saves.check(game.title, part: mine, expected: nil)

        await cloud.holdDownloads(true)
        async let sent: Void = phone.saves.sendWaiting()
        try await eventually { await cloud.isDownloadHeld }
        await cloud.loseConnection(true)
        await cloud.holdDownloads(false)
        await sent
        #expect(await pair.stored() == "harvest 2")

        await cloud.loseConnection(false)
        await cloud.holdDownloads(true)
        async let checked = phone.saves.check(game.title, part: mine, expected: nil)
        try await eventually { await cloud.isDownloadHeld }
        await cloud.loseConnection(true)
        await cloud.holdDownloads(false)
        guard case .ask(.cloudUnavailable) = try await checked else {
            Issue.record("a launch says that the cloud went away")
            return
        }
    }

    @Test func nothingIsSentWhileTheHistoryCannotBeReadWhole() async throws {
        let pair = try await Pair(), phone = pair.phone
        try await pair.playOffline("harvest 3")
        await pair.cloud.damageHistory(of: game.title, by: pair.mac.fake.info.id)
        await phone.saves.sendWaiting()
        #expect(await pair.stored() == "harvest 2")
        guard case .ask(.cloudUnknown) = try await phone.saves.check(game.title, part: mine, expected: nil) else {
            Issue.record("a launch asks between two saves when part of the history can't be read")
            return
        }
        _ = try await pair.mac.saves.check(game.title, part: mine, expected: nil)
        await phone.saves.sendWaiting()
        #expect(await pair.stored() == "harvest 3")
    }

    @Test func aDeviceWritesItsDamagedPartOfTheHistoryAgain() async throws {
        let pair = try await Pair(), before = try await pair.mac.lineage()
        await pair.cloud.damageHistory(of: game.title, by: pair.phone.fake.info.id)
        let damaged = try await pair.mac.lineage()
        #expect(!damaged.isWhole && damaged.entries.count == before.entries.count - 1)
        guard case .ready = try await pair.phone.saves.check(game.title, part: mine, expected: nil) else {
            Issue.record("the phone has its own part of the history")
            return
        }
        #expect(try await pair.mac.lineage() == before)
    }

    @Test func aHistoryThatCannotBeMendedNowIsStillRead() async throws {
        let pair = try await Pair(), phone = pair.phone
        try await pair.playOffline("harvest 3")
        await pair.cloud.damageHistory(of: game.title, by: phone.fake.info.id)
        await pair.cloud.refuseMending(true)
        guard case .ask(.cloudUnknown) = try await phone.saves.check(game.title, part: mine, expected: nil) else {
            Issue.record("a launch asks between two saves when part of the history can't be read")
            return
        }
        await phone.saves.sendWaiting()
        #expect(await pair.stored() == "harvest 2")
        await pair.cloud.refuseMending(false)
        await phone.saves.sendWaiting()
        #expect(await pair.stored() == "harvest 3")
    }

    @Test func aSaveTheHistoryDoesNotKnowIsNotReplacedThoughThisDeviceLeftItThere() async throws {
        let pair = try await Pair(), cloud = pair.cloud
        for station in [pair.phone, pair.mac] { await cloud.holdLineage(of: station.fake.info.id, true) }
        let phone = try pair.phone.restarted(keepingSaves: false)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let brought = Data("brought along".utf8)
        try brought.write(to: folder.appendingPathComponent("save"))
        let found = FoundSave(title: game.title, source: .nxnative, player: nil, kind: .player, consoleUser: nil, digest: FakeDigest.of(brought), saved: Date(), bytes: Int64(brought.count), folder: folder)
        #expect(try await phone.saves.importSave(found, of: game.title, slot: .primary) != nil)
        await phone.saves.sendWaiting()
        #expect(await pair.text(phone) == "brought along")
        #expect(await pair.stored() == "harvest 2")
    }
}
