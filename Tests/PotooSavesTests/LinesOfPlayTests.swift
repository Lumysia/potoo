import Foundation
import GRDB
import PotooBurrow
import PotooFakes
import PotooInterface
import Testing
@testable import PotooSaves

private let mine = SavePart.player(.primary)

private struct Devices {
    let cloud: FakeSaveCloud
    let phone: Station
    let mac: Station
    let pad: Station

    init(startingWith text: String = "h1") async throws {
        let scenario = try await FakeScenario.standard()
        cloud = scenario.cloud
        phone = try Station(scenario.device, cloud: cloud)
        mac = try await Station.mac(beside: scenario)
        let tablet = try await Station.withoutTheGame(beside: scenario)
        try await tablet.fake.install(game, like: scenario.device)
        pad = tablet
        try await phone.play(saving: text)
        try await mac.play()
    }

    func apart(_ saves: [(Station, String)]) async throws {
        await cloud.setStatus(.unavailable(.offline))
        for (station, text) in saves { try await station.play(RecordedDecisions(choosing: .offline), saving: text) }
        await cloud.setStatus(.available(account: "fake-account"))
        for (station, _) in saves { _ = try await station.saves.check(game.title, part: mine, expected: nil) }
    }

    func stored() async -> String? {
        await cloud.stored(game.title, owner: .person(FakeScenario.player)).map { String(decoding: $0.data, as: UTF8.self) }
    }

    func arrive(_ text: String, from station: Station) async {
        await cloud.serverKeeps(Data(text.utf8), version: SaveVersion(digest: FakeDigest.of(text), modified: Date(), device: station.fake.info.id), of: game.title, owner: .person(FakeScenario.player))
    }

    func tell(_ station: Station, whatWasPlayedOn other: Station) async throws {
        let records = try await other.sessions.records(of: game.title)
        try await station.playDatabase.write { db in
            for record in records {
                try db.execute(sql: "INSERT OR IGNORE INTO play_record (session, title, ended, record) VALUES (?, ?, ?, ?)", arguments: [record.session.rawValue, record.title.rawValue, record.ended, try Wire.encode(record)])
            }
        }
    }
}

private extension Station {
    func text() async -> String? {
        await fake.engine.localSaveData(of: game.title).map { String(decoding: $0, as: UTF8.self) }
    }

    @discardableResult
    func answering(_ choice: SaveChoice?, saving text: String? = nil) async throws -> [SaveQuestion] {
        let decisions = RecordedDecisions(choosing: choice)
        try await play(decisions, saving: text)
        return await decisions.questions
    }

    func hasBackup(of text: String) async throws -> Bool {
        try await snapshots().contains { $0.digest == FakeDigest.of(text) }
    }
}

@Suite struct LinesOfPlayTests {
    @Test func aSaveLeftOpenIsAskedAboutOnceThoughItWasPlayedLast() async throws {
        let devices = try await Devices(), phone = devices.phone, mac = devices.mac
        try await devices.apart([(phone, "phone 2"), (mac, "mac 2")])
        try await devices.tell(phone, whatWasPlayedOn: mac)
        #expect(try await phone.answering(.local).count == 1)
        for text in [nil, "phone 3", "phone 4"] { #expect(try await phone.answering(.local, saving: text).isEmpty) }
        #expect(try await phone.saves.standing(of: game.title, part: mine, expected: nil).leftOpen.map(\.digest) == [FakeDigest.of("mac 2")])

        try await devices.apart([(mac, "mac 3")])
        try await devices.tell(phone, whatWasPlayedOn: mac)
        #expect(try await phone.answering(.local).count == 1)
        let asked = try await mac.answering(.local)
        #expect(asked.map { $0.offers.map(\.copy.digest) } == [[FakeDigest.of("phone 4"), FakeDigest.of("mac 3")]])
        #expect(await devices.stored() == "mac 3")
        #expect(try await mac.hasBackup(of: "phone 4"))
    }

    @Test(arguments: [1, 2]) func aNewGameDoesNotReplaceTheLongSaveUnseen(missing: Int) async throws {
        let devices = try await Devices(startingWith: "sixty hours"), pad = devices.pad
        try await devices.apart(Array([(devices.phone, "phone 2"), (devices.mac, "mac 2")].prefix(missing)))
        try await pad.answering(.offline, saving: "new game")
        guard case .ask(let question) = try await pad.saves.check(game.title, part: mine, expected: nil) else {
            Issue.record("the new game went ahead of the save in the cloud")
            return
        }
        #expect(question.offers.map(\.copy.digest) == [FakeDigest.of("sixty hours"), FakeDigest.of("new game")])
        #expect(question.missing.count == missing)

        try await pad.answering(.cloud)
        #expect(await pad.text() == "sixty hours")
        #expect(await devices.stored() == "sixty hours")
        #expect(try await pad.hasBackup(of: "new game"))
        #expect(try await pad.answering(nil).isEmpty)
    }

    @Test func choosingTheNewGameKeepsTheLongSave() async throws {
        let devices = try await Devices(startingWith: "sixty hours"), pad = devices.pad
        try await devices.apart([(devices.phone, "phone 2")])
        try await pad.answering(.offline, saving: "new game")
        try await pad.answering(.local, saving: "new game, day 2")
        #expect(await devices.stored() == "new game, day 2")
        #expect(try await pad.hasBackup(of: "sixty hours"))
    }

    @Test func goingOnFromAnOlderSaveIsAskedOnceAndThenWhereTheNewerOneIs() async throws {
        let devices = try await Devices(), pad = devices.pad, mac = devices.mac
        try await devices.apart([(mac, "mac 2")])
        let asked = try await pad.answering(.cloud)
        guard case .cloudBehind(let newest, let offers) = asked.first, asked.count == 1 else {
            Issue.record("the older save was taken without saying so: \(asked)")
            return
        }
        #expect(newest?.digest == FakeDigest.of("mac 2"))
        #expect(offers.map(\.isOlder) == [true])
        #expect(await pad.text() == "h1")
        #expect(try await pad.answering(nil).isEmpty)
        #expect(try await pad.answering(nil, saving: "pad 2").isEmpty)

        let there = try await mac.answering(.cloud)
        #expect(there.map { $0.offers.map(\.copy.digest) } == [[FakeDigest.of("pad 2"), FakeDigest.of("mac 2")]])
        #expect(await mac.text() == "pad 2")
        #expect(try await mac.hasBackup(of: "mac 2"))
        #expect(try await pad.answering(nil).isEmpty)
    }

    @Test func theSavesPageSaysThatASaveTheHistoryDoesNotKnowIsLeftOpen() async throws {
        let devices = try await Devices(), phone = devices.phone, mac = devices.mac
        await devices.cloud.holdLineage(of: mac.fake.info.id, true)
        try await devices.apart([(mac, "mac 2")])
        try await devices.tell(phone, whatWasPlayedOn: mac)
        func isShown() async throws -> Bool { try await phone.saves.standing(of: game.title, part: mine, expected: nil).isUnknownSaveLeftOpen }
        #expect(try await !isShown())
        #expect(try await phone.answering(.local).count == 1)
        #expect(try await isShown())
        await devices.cloud.holdLineage(of: mac.fake.info.id, false)
        #expect(try await !isShown())
    }

    @Test func threeLinesOfPlayBecomeOneAcrossRestarts() async throws {
        let devices = try await Devices(), phone = devices.phone, mac = devices.mac
        try await devices.pad.answering(nil)
        let pad = try devices.pad.restarted()
        try await devices.apart([(phone, "phone 2"), (mac, "mac 2"), (pad, "pad 2")])

        #expect(try await phone.answering(.local, saving: "phone 3").first?.missing.count == 2)
        #expect(try await phone.restarted().answering(nil).isEmpty)
        #expect(await devices.stored() == "phone 3")

        let onMac = try await mac.restarted().answering(.local, saving: "mac 3")
        #expect(onMac.first?.missing.map(\.digest) == [FakeDigest.of("pad 2")])
        #expect(try await mac.hasBackup(of: "phone 3"))
        #expect(await devices.stored() == "mac 3")

        let onPad = try await pad.restarted().answering(.cloud, saving: "all 4")
        #expect(onPad.first?.missing.isEmpty == true)
        #expect(try await pad.hasBackup(of: "pad 2"))

        for station in [phone, mac, pad] {
            #expect(try await station.restarted().answering(nil).isEmpty)
            #expect(await station.text() == "all 4")
            #expect(try await station.lineage().heads.map(\.digest) == [FakeDigest.of("all 4")])
            #expect(try await station.saves.standing(of: game.title, part: mine, expected: nil).leftOpen.isEmpty)
        }
        #expect(try await phone.hasBackup(of: "phone 3"))
    }

    @Test func aThirdDeviceComingBackAfterTheAnswerIsStillAsked() async throws {
        let devices = try await Devices(), phone = devices.phone, mac = devices.mac, pad = devices.pad
        try await pad.answering(nil)
        await devices.cloud.holdLineage(of: pad.fake.info.id, true)
        try await devices.apart([(phone, "phone 2"), (mac, "mac 2"), (pad, "pad 2")])
        await devices.arrive("mac 2", from: mac)
        #expect(try await phone.answering(.local, saving: "phone 3").first?.missing.isEmpty == true)
        await devices.cloud.holdLineage(of: pad.fake.info.id, false)

        #expect(try await phone.answering(.local).first?.missing.map(\.digest) == [FakeDigest.of("pad 2")])
        let asked = try await pad.answering(.local)
        #expect(asked.map { $0.offers.map(\.copy.digest) } == [[FakeDigest.of("phone 3"), FakeDigest.of("pad 2")]])
        #expect(try await pad.hasBackup(of: "phone 3"))
    }

    @Test func oppositeAnswersGivenBeforeTheOtherArrivedAreAskedAboutAgain() async throws {
        let devices = try await Devices(), phone = devices.phone, mac = devices.mac
        try await devices.apart([(phone, "phone 2"), (mac, "mac 2")])
        await devices.arrive("mac 2", from: mac)
        await devices.cloud.holdLineage(of: phone.fake.info.id, true)
        try await phone.answering(.local)
        await devices.arrive("phone 2", from: phone)
        #expect(try await mac.answering(.local).count == 1)
        await devices.arrive("mac 2", from: mac)

        #expect(try await mac.hasBackup(of: "phone 2"))
        #expect(try await phone.hasBackup(of: "mac 2"))
        await devices.cloud.holdLineage(of: phone.fake.info.id, false)
        let asked = try await phone.answering(.cloud)
        #expect(asked.map { $0.offers.map(\.copy.digest) } == [[FakeDigest.of("mac 2"), FakeDigest.of("phone 2")]])
        for station in [phone, mac] {
            #expect(try await station.answering(nil).isEmpty)
            #expect(await station.text() == "mac 2")
        }
    }

    @Test func anOlderPotooThatSettlesALineLeftOpenKeepsThatSaveAsABackup() async throws {
        let devices = try await Devices(), phone = devices.phone, mac = devices.mac, pad = devices.pad
        try await devices.apart([(phone, "phone 2"), (mac, "mac 2")])
        try await phone.answering(.local, saving: "phone 3")
        let heads = try await phone.lineage().heads, ours = try #require(heads.first { $0.digest == FakeDigest.of("phone 3") })
        #expect(heads.count == 2)
        try await devices.cloud.append(SaveLineageEntry(title: game.title, part: mine, digest: ours.digest, parents: heads.map(\.id), device: pad.fake.info.id, gameBuild: nil, at: Date(), origin: .chosen, source: ours.id), owner: .person(FakeScenario.player), by: pad.fake.info.id)

        #expect(try await phone.answering(nil).isEmpty)
        #expect(try await phone.saves.standing(of: game.title, part: mine, expected: nil).leftOpen.isEmpty)
        #expect(try await mac.answering(nil).isEmpty)
        #expect(await mac.text() == "phone 3")
        #expect(try await mac.hasBackup(of: "mac 2"))
    }

    @Test func theSameBytesOnTwoDevicesAreOneLineWhateverTheirClocks() async throws {
        let devices = try await Devices(), phone = devices.phone, mac = devices.mac
        try await devices.apart([(phone, "same"), (mac, "same")])
        #expect(try await phone.lineage().heads.count == 2)
        let old = try #require(try await phone.snapshots().first { $0.digest == FakeDigest.of("h1") })
        for station in [phone, mac] { #expect(try await station.answering(nil).isEmpty) }
        #expect(try await phone.lineage().heads.count == 1)

        try await devices.apart([(phone, "again"), (mac, "again")])
        try await phone.saves.restore(old)
        #expect(try await phone.lineage().heads.map(\.digest) == [FakeDigest.of("h1")])
        #expect(try await mac.answering(nil).isEmpty)
        #expect(await mac.text() == "h1")
    }

    @Test(arguments: [SaveChoice.local, .cloud]) func anAnswerAboutASaveThatChangedMeanwhileTakesNothing(choice: SaveChoice) async throws {
        let devices = try await Devices(), phone = devices.phone
        try await devices.apart([(phone, "phone 2"), (devices.mac, "mac 2")])
        await devices.arrive("mac 2", from: devices.mac)
        guard case .ask(let question) = try await phone.saves.check(game.title, part: mine, expected: nil) else {
            Issue.record("two lines of play must be asked about")
            return
        }
        await phone.fake.engine.setLocalSave(Data("imported meanwhile".utf8), of: game.title)
        await #expect(throws: Reason.cloudChanged) { try await phone.saves.plan(game.title, playing: .primary, decisions: [mine: question.decision(choice)]) }
        #expect(await phone.text() == "imported meanwhile")
        #expect(await devices.stored() == "mac 2")
        #expect(try await phone.lineage().heads.count == 2)
    }

    @Test func aStoreFromBeforeLinesCouldStayOpenKeepsWhatItHolds() throws {
        let database = try DatabaseQueue()
        try SavesTables.deviceMigrator().migrate(database, upTo: "saves.device.v2")
        let rows = SaveRows(of: FakeScenario.player)
        let entry = SaveLineageEntry(id: "before", title: game.title, part: mine, digest: "sha256:old", parents: [], device: "phone", gameBuild: nil, at: Date(timeIntervalSince1970: 1_780_000_000), origin: .played)
        try database.write { db in
            _ = try SaveRows.setFirst(rows, in: db)
            try rows.insert(entry, in: db)
            try rows.addSnapshot(of: game.title, part: mine, kind: "commit", number: 1, gameBuild: "", digest: entry.digest, taken: entry.at, entry: entry.id, folder: "kept", in: db)
        }
        try SavesTables.deviceMigrator().migrate(database)
        try database.write { db in
            #expect(try rows.entries(of: game.title, part: mine, in: db) == [entry])
            #expect(try rows.currentEntry(of: game.title, part: mine, in: db) == entry.id)
            #expect(try rows.snapshots(of: game.title, part: mine, in: db).count == 1)
            #expect(try rows.leftOpen(of: game.title, part: mine, in: db).isEmpty)
            try rows.leaveOpen(["away"], of: game.title, part: mine, in: db)
            #expect(try rows.leftOpen(of: game.title, part: mine, in: db) == ["away"])
        }
    }
}
