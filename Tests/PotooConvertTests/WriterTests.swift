import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooConvert

private let title = Names.title
private let usual = "Application Support/nxnative/\(title)/save"

@Suite struct WriterTests {
    @Test func aDeviceSaveTheIdsAndThePlayHistoryGoInThroughTheModules() async throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac], cloud: [ManifestCloud(id: "c", owner: "ada")])
        let tree = snap.device("mac")
        tree.macSave(usual, marker: "the farm on day 40")
        tree.writeMac("Application Support/NX2Apple/device-uid", "00112233AABBCCDD\n")
        snap.cloud("c").write("\(title)/\(PlayerProfiles.cloudStem(person: "burrow-ada")).uid", "0011223344556677" + "78626c0000000001\n")
        tree.writeMac("Application Support/NS Port Builder/play-sessions.json", String(decoding: jsonData(["schema": 1, "games": [title: ["seconds": 5400, "dailySeconds": ["2026-12-01": 3600, "2026-12-02": 1800]]]]), as: UTF8.self))
        let plan = try snap.plan()
        let scenario = try await FakeScenario.standard()
        let device = scenario.device

        let writer = try ConversionWriter(snapshotAt: snap.root, plan: plan)
        let target = ConversionTarget(person: "ada", oldDevice: "mac", newDevices: ["mac": device.info.id], slot: .primary)
        let notInstalled = try await writer.write(target, runtime: device.engine, saves: device.saves, play: device.sessions, settings: device.settings, engineSetting: { _, _, _ in nil }, gameBuild: { _ in nil }, scratch: snap.scratch.url("staging"))
        #expect(notInstalled.saves.keys.map(\.rawValue) == [title])
        #expect(notInstalled.playRecords == 0)
        #expect(notInstalled.skipped.contains("play of \(title): not installed here; install it and run again"))
        let report = try await writer.write(target, runtime: device.engine, saves: device.saves, play: device.sessions, settings: device.settings, engineSetting: { _, _, _ in nil }, gameBuild: { _ in "build-1" }, scratch: snap.scratch.url("staging"))

        #expect(report.identity == "00112233aabbccdd")
        #expect(await device.engine.adoptedIdentity == "00112233aabbccdd")
        #expect(report.saves.keys.map(\.rawValue) == [title])
        #expect(report.playRecords == 2)
        #expect(report.consoleUsers == [TitleID(title): "0011223344556677"])
        #expect(await device.saves.policy(of: TitleID(title)).consoleUser == "0011223344556677")
        #expect(try await device.sessions.playTime(of: TitleID(title)) == .seconds(5400))
        let later = snap.scratch.url("later")
        try FileManager.default.createDirectory(at: later, withIntermediateDirectories: true)
        try Data("the farm on day 41".utf8).write(to: later.appendingPathComponent("save"))
        let played = try #require(try await device.saves.importSave(FoundSave(title: TitleID(title), source: .files, player: nil, digest: "played-on-in-potoo", saved: Date(), bytes: 18, folder: later), of: TitleID(title), slot: .primary))
        var asTheEngineHashes = plan
        asTheEngineHashes.people[0].saves[0].chosen?.fingerprint.hash = try #require(report.saves[TitleID(title)]).digest.rawValue
        let again = try await ConversionWriter(snapshotAt: snap.root, plan: asTheEngineHashes).write(target, runtime: device.engine, saves: device.saves, play: device.sessions, settings: device.settings, engineSetting: { _, _, _ in nil }, gameBuild: { _ in "build-1" }, scratch: snap.scratch.url("staging"))
        #expect(again.playRecords == 0)
        #expect(again.saves.isEmpty)
        #expect(again.skipped.contains("save of \(title): already in Potoo's history"))
        #expect(try await device.saves.lineage(of: TitleID(title), part: .player(.primary)).heads.map(\.digest) == [played.digest])
    }

    @Test func theOlderCopyOfTheWrittenDeviceIsKeptAsASnapshotOnce() async throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac], cloud: [ManifestCloud(id: "c", owner: "ada")])
        let tree = snap.device("mac")
        tree.macSave(usual, marker: "the mac's own farm", modified: 1_700_000_000)
        let cloud = snap.cloudCopy("c", marker: "the farm played on a phone", modified: 1_700_009_000)
        let plan = try snap.plan()
        let save = try #require(plan.person("ada").saves.first)
        let older = try #require(save.alternatives.first?.copy)
        #expect(save.chosen?.fingerprint.hash == cloud.hash)
        #expect(older.source == "mac")
        let device = try await FakeScenario.standard().device
        let writer = try ConversionWriter(snapshotAt: snap.root, plan: plan)
        #expect(writer.checkSaves(scratch: snap.scratch.url("check")).allSatisfy { $0.hasPrefix("ok") })

        let target = ConversionTarget(person: "ada", oldDevice: "mac", newDevices: ["mac": device.info.id], slot: .primary)
        let report = try await writer.write(target, runtime: device.engine, saves: device.saves, play: device.sessions, settings: device.settings, engineSetting: { _, _, _ in nil }, gameBuild: { _ in "build-1" }, scratch: snap.scratch.url("staging"))
        let digest = Digest(try #require(older.fingerprint.hash))
        #expect(report.kept == [TitleID(title): [digest]])
        let snapshots = try await device.saves.snapshots(of: TitleID(title), part: .player(.primary)).filter { $0.digest == digest }
        #expect(snapshots.count == 1)
        #expect(snapshots.first?.taken == older.fingerprint.saved)

        _ = try await writer.write(target, runtime: device.engine, saves: device.saves, play: device.sessions, settings: device.settings, engineSetting: { _, _, _ in nil }, gameBuild: { _ in "build-1" }, scratch: snap.scratch.url("staging"))
        #expect(try await device.saves.snapshots(of: TitleID(title), part: .player(.primary)).filter { $0.digest == digest }.count == 1)

        let phone = ConversionTarget(person: "ada", oldDevice: "phone", newDevices: ["phone": device.info.id], slot: .primary)
        let elsewhere = try await writer.write(phone, runtime: device.engine, saves: device.saves, play: device.sessions, settings: device.settings, engineSetting: { _, _, _ in nil }, gameBuild: { _ in "build-1" }, scratch: snap.scratch.url("staging"))
        #expect(elsewhere.kept.isEmpty)
    }

    @Test func choicesEveryDeviceSharedArePersonalAndTheRestStayWithTheirKindOfDevice() async throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac, Names.phone])
        let list: [String: Any] = ["game": title, "schema": 1, "settings": [
            ["env": "DM_FPS_TARGET", "kind": "choice", "section": "Game", "label": "Frame rate", "note": "", "default": "60", "options": [["30", "30 fps"], ["60", "60 fps"]]],
            ["env": "DM_RENDER_SCALE", "kind": "range", "section": "Game", "label": "Render scale", "note": "", "default": "1.0", "min": 0.5, "max": 1.0, "step": 0.05],
        ]]
        snap.launcher("mac").json("\(title).json", list)
        snap.launcher("phone").json("\(title).json", list)
        snap.device("mac").macPlist("org.nxnative.\(title.lowercased())", ["launcher.DM_FPS_TARGET": "30", "launcher.DM_RENDER_SCALE": "0.5"])
        snap.device("phone").plist("Library/Preferences/dev.nx2apple.shell.game.\(title).plist", ["launcher.DM_RENDER_SCALE": "0.5"])
        snap.device("mac").macPlist("io.github.lumysia.nx2apple-online", ["consolePrompt": false])
        let plan = try snap.plan()
        let scenario = try await FakeScenario.standard()
        let device = try await FakeDevice.make(world: scenario.world, person: FakeScenario.player, deviceClass: .mac, cloud: scenario.cloud, hosts: [scenario.host])
        let engineSetting: EngineSetting = { _, name, value in
            switch name {
            case "DM_FPS_TARGET": ("engine.fake.frame-rate", .int(Int(value)!))
            case "DM_RENDER_SCALE": ("engine.fake.render-scale", .double(Double(value)!))
            default: nil
            }
        }
        let writer = try ConversionWriter(snapshotAt: snap.root, plan: plan)
        let target = ConversionTarget(person: "ada", oldDevice: "mac", newDevices: ["mac": device.info.id], slot: .primary)

        let notInstalled = try await writer.write(target, runtime: device.engine, saves: device.saves, play: device.sessions, settings: device.settings, engineSetting: engineSetting, gameBuild: { _ in nil }, scratch: snap.scratch.url("staging"))
        #expect(notInstalled.settings.isEmpty)
        #expect(notInstalled.skipped.contains("settings of \(title): not installed here; install it and run again"))

        let report = try await writer.write(target, runtime: device.engine, saves: device.saves, play: device.sessions, settings: device.settings, engineSetting: engineSetting, gameBuild: { _ in "build-1" }, scratch: snap.scratch.url("staging"))
        #expect(report.settings.count == 2)
        #expect(report.skipped.contains { $0.hasPrefix("app-wide consolePrompt=") && $0.hasSuffix("Potoo has nothing like it") })
        #expect(await device.settings.value(of: "engine.fake.frame-rate", for: TitleID(title)) == ResolvedSetting(value: .int(30), layer: .deviceClass))
        #expect(await device.settings.value(of: "engine.fake.render-scale", for: TitleID(title)) == ResolvedSetting(value: .double(0.5), layer: .person))

        try await device.settings.set("engine.fake.render-scale", to: .double(0.75), layer: .person, for: TitleID(title))
        let again = try await writer.write(target, runtime: device.engine, saves: device.saves, play: device.sessions, settings: device.settings, engineSetting: engineSetting, gameBuild: { _ in "build-1" }, scratch: snap.scratch.url("staging"))
        #expect(again.settings.isEmpty)
        #expect(again.skipped.contains("\(title) DM_RENDER_SCALE=0.5: already chosen in Potoo"))
        #expect(await device.settings.value(of: "engine.fake.render-scale", for: TitleID(title)) == ResolvedSetting(value: .double(0.75), layer: .person))
    }

    @Test func aCloudCopyUnpacksToTheSameSave() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac], cloud: [ManifestCloud(id: "c", owner: "ada")])
        let packed = snap.cloudCopy("c", marker: "a cloud save", modified: 1_700_000_500)
        let folder = snap.scratch.url("unpacked")
        try SaveStaging.unpack(snap.cloud("c").url("\(title)/save.dmsync"), into: folder)
        let unpacked = try SavePacker.fingerprint(of: LocalSaveFolders(base: folder.appendingPathComponent("save"), includesDeviceSave: true))
        #expect(unpacked == packed)
    }
}
