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
        let target = ConversionTarget(person: "ada", oldDevice: "mac", newDevices: ["mac": device.info.id])
        let report = try await writer.write(target, runtime: device.engine, saves: device.saves, play: device.sessions, gameBuild: { _ in "build-1" }, scratch: snap.scratch.url("staging"))

        #expect(report.identity == "00112233aabbccdd")
        #expect(await device.engine.adoptedIdentity == "00112233aabbccdd")
        #expect(report.saves.keys.map(\.rawValue) == [title])
        #expect(report.playRecords == 2)
        #expect(report.consoleUsers == [TitleID(title): "0011223344556677"])
        #expect(await device.saves.policy(of: TitleID(title)).consoleUser == "0011223344556677")
        #expect(await device.sessions.playTime(of: TitleID(title)) == .seconds(5400))
        let again = try await writer.write(target, runtime: device.engine, saves: device.saves, play: device.sessions, gameBuild: { _ in "build-1" }, scratch: snap.scratch.url("staging"))
        #expect(again.playRecords == 0)
        #expect(Set(again.saves.keys) == Set(report.saves.keys))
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
