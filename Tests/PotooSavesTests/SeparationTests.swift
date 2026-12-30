import Foundation
import GRDB
import PotooFakes
import PotooInterface
import Testing
@testable import PotooSaves

private struct Before {
    var saves: [FakeJointSave]

    func entry(_ index: Int, on device: DeviceRef) -> SaveLineageEntry {
        SaveLineageEntry(id: "old-\(index)", title: game.title, part: .player(.primary), digest: saves[index].digest, parents: index == 0 ? [] : ["old-\(index - 1)"], device: device, gameBuild: "old-build", at: Date(timeIntervalSince1970: 1_790_000_000 + Double(index)), origin: .played)
    }

    func leave(_ index: Int, on station: Station, cloud cloudIndex: Int? = nil) async throws {
        let device = station.fake.info.id
        await station.fake.engine.setJointSave(saves[index], of: game.title)
        if let cloudIndex {
            await station.cloud.setJointSave(saves[cloudIndex], of: game.title, history: (0...cloudIndex).map { entry($0, on: device) })
        }
        let snapshots = station.fake.storage.folder(.snapshots)
        for version in 0...index {
            let folder = snapshots.appendingPathComponent("before/\(version)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let both = await station.fake.engine.saveKinds(of: try #require(await station.fake.installer.state(of: game.title).current)).count > 1
            for (kind, data) in saves[version].parts {
                try data.write(to: folder.appendingPathComponent(kind == .device && both ? "save_device" : "save"))
            }
        }
        try await station.saveDatabase.write { db in
            for version in 0...index {
                let entry = entry(version, on: device)
                try leaveBeforeHolders(entry, kept: true, in: db)
                try db.execute(
                    sql: "INSERT INTO saves_snapshot (title, slot, kind, commitNumber, gameBuild, digest, taken, entry, folder) VALUES (?, 1, 'commit', ?, 'old-build', ?, ?, ?, ?)",
                    arguments: [game.title.rawValue, version + 1, entry.digest.rawValue, entry.at, entry.id, "before/\(version)"]
                )
            }
            try db.execute(sql: "UPDATE saves_lineage SET appended = 1")
        }
    }
}

private func island(_ text: String) -> FakeJointSave { FakeJointSave([.device: Data(text.utf8)]) }
private func farm(_ player: String, _ device: String) -> FakeJointSave { FakeJointSave([.player: Data(player.utf8), .device: Data(device.utf8)]) }

private extension Station {
    func local(_ part: SavePart) async -> String? {
        await fake.engine.localSaveData(of: game.title, part: part).map { String(decoding: $0, as: UTF8.self) }
    }

    func before() async throws -> [String] {
        try await saveDatabase.read { db in
            try ["saves_lineage", "saves_current", "saves_snapshot"].flatMap { table in
                try Row.fetchAll(db, sql: "SELECT * FROM \(table) ORDER BY 1").map { "\(table) \($0)" }
            }
        }
    }
}

private let person = SaveOwner.person(FakeScenario.player)
private let house = SaveOwner.device(of: FakeScenario.player)
private let first = SavePart.player(.primary)

@Suite struct SeparationTests {
    @Test func aDeviceWithASavesStoreFromBeforePlayersOpensAndKeepsWhatThatStoreHeld() async throws {
        let device = try DatabaseQueue()
        try SavesTables.playerMigrator().migrate(device)
        let old = SaveLineageEntry(id: "before-players", title: game.title, part: .player(.primary), digest: Digest.sha256(of: Data("old".utf8)), parents: [], device: "device", gameBuild: "old-build", at: Date(timeIntervalSince1970: 1_780_000_000), origin: .played)
        try await device.write { db in try leaveBeforeHolders(old, kept: false, in: db) }

        let scenario = try await FakeScenario.standard()
        let station = try Station(scenario.device, cloud: scenario.cloud, deviceDatabase: device)
        #expect(try await device.read { db in try SavesTables.titles(in: db) }.isEmpty)
        #expect(try await device.read { db in try String.fetchAll(db, sql: "SELECT id FROM saves_lineage_before_players") } == [old.id])
        _ = try station.restarted()
    }

    @Test func aDevicesSaveGoesOnUnderTheDeviceWithoutAQuestion() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setSaveKinds([.device], of: game.title)
        try await Before(saves: [island("day 1"), island("day 2")]).leave(1, on: phone, cloud: 1)
        let before = try await phone.before()

        let asked = RecordedDecisions(choosing: nil)
        let commit = try #require(try await phone.play(asked, saving: "day 3"))
        #expect(await asked.questions.isEmpty)
        #expect(commit.part == .device)
        #expect(await phone.local(.device) == "day 3")
        #expect(await phone.inCloud(house) == "day 3")
        #expect(await phone.inCloud(person) == nil)
        let history = try await phone.saves.lineage(of: game.title, part: .device)
        #expect(history.heads.map(\.digest) == [commit.digest])
        #expect(history.heads.first?.parents == ["old-1"])
        #expect(await phone.saves.parts(of: game.title, for: .primary) == [.device])

        #expect(try await phone.before() == before)
        #expect(await phone.cloud.jointSave(of: game.title)?.digest == island("day 2").digest)
    }

    @Test func aGameThatKeepsBothGetsEachInItsOwnPlaceWithoutAQuestion() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setSaveKinds([.player, .device], of: game.title)
        try await Before(saves: [farm("mira 1", "house 1"), farm("mira 2", "house 2")]).leave(1, on: phone, cloud: 1)

        let asked = RecordedDecisions(choosing: nil)
        try await phone.play(asked, saving: "mira 3")
        #expect(await asked.questions.isEmpty)
        #expect(await phone.local(first) == "mira 3")
        #expect(await phone.local(.device) == "house 2")
        #expect(await phone.inCloud(person) == "mira 3")
        #expect(await phone.inCloud(house) == "house 2")
        let again = RecordedDecisions(choosing: nil)
        try await phone.play(again)
        #expect(await again.questions.isEmpty)
    }

    @Test(arguments: [Set([SaveKind.device]), [.player], [.player, .device]])
    func aDeviceBehindTheCloudTakesTheNewerSaveWithoutAQuestion(_ kinds: Set<SaveKind>) async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setSaveKinds(kinds, of: game.title)
        func version(_ number: Int) -> FakeJointSave { FakeJointSave(Dictionary(uniqueKeysWithValues: kinds.map { ($0, Data("\($0) \(number)".utf8)) })) }
        try await Before(saves: [version(1), version(2)]).leave(0, on: phone, cloud: 1)

        let asked = RecordedDecisions(choosing: nil)
        try await phone.play(asked)
        #expect(await asked.questions.isEmpty)
        for kind in kinds { #expect(await phone.local(SavePart(kind, of: .primary)) == "\(kind) 2") }
    }

    @Test(arguments: [Set([SaveKind.device]), [.player], [.player, .device]])
    func aDeviceAheadOfTheCloudIsAskedOnceAndSendsItsSave(_ kinds: Set<SaveKind>) async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setSaveKinds(kinds, of: game.title)
        func version(_ number: Int) -> FakeJointSave { FakeJointSave(Dictionary(uniqueKeysWithValues: kinds.map { ($0, Data("\($0) \(number)".utf8)) })) }
        try await Before(saves: [version(1), version(2)]).leave(1, on: phone, cloud: 0)

        let asked = RecordedDecisions(choosing: .local), again = RecordedDecisions(choosing: nil)
        try await phone.play(asked)
        await phone.saves.sendWaiting()
        #expect(await Set(asked.kinds) == kinds)
        try await phone.play(again)
        #expect(await again.questions.isEmpty)
        for kind in kinds {
            #expect(await phone.local(SavePart(kind, of: .primary)) == "\(kind) 2")
            #expect(await phone.inCloud(kind == .device ? house : person) == "\(kind) 2")
        }
    }

    @Test func whatADeviceOnTheOldAppPlayedSinceIsAskedWhenItUpdates() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let mac = try await Station.mac(beside: scenario)
        for station in [phone, mac] { await station.fake.engine.setSaveKinds([.device], of: game.title) }
        let before = Before(saves: [island("day 1"), island("day 2 on the old app")])
        try await before.leave(0, on: phone, cloud: 0)
        try await phone.play(saving: "day 2 on the new app")
        try await before.leave(1, on: mac, cloud: 1)

        let left = RecordedDecisions(choosing: nil)
        await #expect(throws: Reason.cancelled) { try await mac.play(left) }
        #expect(await left.questions.count == 1)
        #expect(await left.kinds == [.device])
        #expect(await mac.local(.device) == "day 2 on the old app")

        let asked = RecordedDecisions(choosing: .local)
        try await mac.play(asked)
        #expect(await asked.questions.count == 1)
        #expect(await mac.inCloud(house) == "day 2 on the old app")
        #expect(try await mac.saves.snapshots(of: game.title, part: .device).contains { $0.digest == island("day 2 on the new app").digest })
        let phoneNow = RecordedDecisions(choosing: nil)
        try await phone.play(phoneNow)
        #expect(await phoneNow.questions.isEmpty)
        #expect(await phone.local(.device) == "day 2 on the old app")
    }

    @Test func whatAnotherDevicePlayedInTheOldPlaceIsTakenWhenThisOneUpdates() async throws {
        let scenario = try await FakeScenario.standard()
        let mac = try Station(scenario.device, cloud: scenario.cloud)
        await mac.fake.engine.setSaveKinds([.device], of: game.title)
        let before = Before(saves: [island("day 1"), island("day 2")])
        try await before.leave(1, on: mac, cloud: 1)
        var history = (0...1).map { before.entry($0, on: scenario.device.info.id) }
        for index in history.indices { history[index].part = .device }
        history.append(SaveLineageEntry(id: "tablet-1", title: game.title, part: .device, digest: FakeDigest.of("day 3"), parents: ["old-1"], device: "tablet", peer: "tablet-peer", gameBuild: "build", at: Date(timeIntervalSince1970: 1_790_000_100), origin: .played))
        await scenario.cloud.setUnownedDevice(Data("day 3".utf8), of: game.title, history: history)

        let asked = RecordedDecisions(choosing: nil)
        try await mac.play(asked, saving: "day 4")
        #expect(await asked.questions.isEmpty)
        #expect(await mac.inCloud(house) == "day 4")
        let lineage = try await mac.saves.lineage(of: game.title, part: .device)
        #expect(lineage.heads.first?.parents == ["tablet-1"])
        #expect(lineage.heads.count == 1)
    }

    @Test func twoPeopleOnTheirOwnDevicesEachKeepTheirs() async throws {
        let scenario = try await FakeScenario.standard()
        let noor = Player(id: "noor", name: "Noor", avatar: PlayerAvatar(animal: "hare", color: "green"), person: "person-noor")
        let hers = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let duo = try Station(hers.device, cloud: hers.cloud, player: noor)
        for (station, name) in [(phone, "mira"), (duo, "noor")] {
            await station.fake.engine.setSaveKinds([.player, .device], of: game.title)
            try await Before(saves: [farm("\(name) 1", "\(name)'s house 1"), farm("\(name) 2", "\(name)'s house 2")]).leave(1, on: station, cloud: 1)
        }

        for (station, name, owner) in [(phone, "mira", person), (duo, "noor", SaveOwner.person("person-noor"))] {
            let asked = RecordedDecisions(choosing: nil)
            try await station.play(asked, saving: "\(name) 3")
            #expect(await asked.questions.isEmpty)
            #expect(await station.local(first) == "\(name) 3")
            #expect(await station.local(.device) == "\(name)'s house 2")
            #expect(await station.inCloud(owner) == "\(name) 3")
            #expect(await station.inCloud(name == "mira" ? house : .device(of: "person-noor")) == "\(name)'s house 2")
        }
        #expect(await phone.inCloud(.person("person-noor")) == nil)
        #expect(await duo.inCloud(person) == nil)
    }

    @Test func playersOfOneDeviceShareItsSaveAndNobodyIsAsked() async throws {
        let scenario = try await FakeScenario.standard()
        let ines = Player(id: "ines", name: "Ines", avatar: PlayerAvatar(animal: "hare", color: "green"), slot: UserSlot(rawValue: 2)!)
        let phone = try Station(scenario.device, cloud: scenario.cloud, others: [ines])
        let shared = try Station(scenario.device, cloud: scenario.cloud, player: ines, others: [Station.mira], deviceDatabase: phone.deviceDatabase)
        await phone.fake.engine.setSaveKinds([.device], of: game.title)
        try await Before(saves: [island("day 1")]).leave(0, on: phone, cloud: 0)

        for (station, day) in [(shared, "day 2"), (phone, "day 3")] {
            let asked = RecordedDecisions(choosing: nil)
            try await station.play(asked, saving: day)
            #expect(await asked.questions.isEmpty)
            #expect(await station.local(.device) == day)
        }
        #expect(await phone.inCloud(house) == "day 3")
        #expect(try await phone.saves.lineage(of: game.title, part: .device).heads.count == 1)
    }

    @Test func backupsComeAlongAndTheOldOnesStay() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setSaveKinds([.player, .device], of: game.title)
        try await Before(saves: [farm("mira 1", "house 1"), farm("mira 2", "house 2")]).leave(1, on: phone, cloud: 1)

        for (part, text) in [(first, "mira 1"), (.device, "house 1")] {
            let backups = try await phone.saves.snapshots(of: game.title, part: part)
            #expect(backups.count == 2)
            let oldest = try #require(backups.first { $0.digest == FakeDigest.of(Data(text.utf8)) })
            try await phone.saves.restore(oldest)
            #expect(await phone.local(part) == text)
        }
        let snapshots = phone.fake.storage.folder(.snapshots)
        #expect(try Data(contentsOf: snapshots.appendingPathComponent("before/0/save")) == Data("mira 1".utf8))
        #expect(try Data(contentsOf: snapshots.appendingPathComponent("before/0/save_device")) == Data("house 1".utf8))
    }

    @Test func aRunCutShortStartsOverAndAddsNothingTwice() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setSaveKinds([.player, .device], of: game.title)
        try await Before(saves: [farm("mira 1", "house 1"), farm("mira 2", "house 2")]).leave(1, on: phone, cloud: 1)
        try await phone.deviceDatabase.write { db in
            try db.execute(sql: "CREATE TEMP TRIGGER refuse BEFORE INSERT ON saves_separated BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }
        await #expect(throws: Reason.self) { try await phone.play(RecordedDecisions(choosing: nil)) }
        #expect(try await phone.deviceDatabase.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM saves_lineage") } == 0)
        try await phone.deviceDatabase.write { db in try db.execute(sql: "DROP TRIGGER refuse") }

        let asked = RecordedDecisions(choosing: nil)
        try await phone.restarted().play(asked)
        #expect(await asked.questions.isEmpty)
        #expect(try await phone.saves.snapshots(of: game.title, part: .device).count == 2)
        #expect(await phone.local(first) == "mira 2")
    }

    @Test func aPlayersSavesGoWithThemAndTheDevicesStay() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setSaveKinds([.player, .device], of: game.title)
        try await Before(saves: [farm("mira 1", "house 1")]).leave(0, on: phone, cloud: 0)
        try await phone.play(saving: "mira 2")

        try await phone.saves.eraseSaves(of: .primary)
        #expect(await phone.local(first) == nil)
        #expect(await phone.local(.device) == "house 1")
        #expect(try await phone.saves.snapshots(of: game.title, part: first).isEmpty)
        #expect(try await !phone.saves.snapshots(of: game.title, part: .device).isEmpty)
        #expect(await phone.inCloud(person) == "mira 2")
    }

    @Test func aGameNoEngineHerePlaysDoesNotKeepAPlayersSaves() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setSaveKinds([.player, .device], of: game.title)
        try await phone.play(saving: "mira 1")
        try await phone.deviceDatabase.write { db in
            try db.execute(
                sql: "INSERT INTO saves_lineage (id, holder, title, slot, entry, appended, kept) SELECT id || '-newer', holder, ?, slot, entry, appended, kept FROM saves_lineage",
                arguments: [Station.newer.rawValue]
            )
        }

        try await phone.saves.eraseSaves(of: .primary)
        #expect(await phone.local(first) == nil)
        #expect(try await phone.deviceDatabase.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM saves_lineage WHERE slot = ?", arguments: [UserSlot.primary.rawValue]) } == 0)
    }

    @Test func aFirstPlayerWhoseGameKeepsOnlyTheDevicesSaveTakesNothingAlong() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setSaveKinds([.device], of: game.title)
        try await Before(saves: [island("day 1")]).leave(0, on: phone, cloud: 0)
        try await phone.saves.eraseSaves(of: .primary)
        #expect(await phone.local(.device) == "day 1")
        #expect(try await phone.play() == nil)
        #expect(await phone.local(.device) == "day 1")
    }
}
