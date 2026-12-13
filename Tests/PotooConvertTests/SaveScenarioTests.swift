import Foundation
import Testing
@testable import PotooConvert

private let title = Names.title
private let usual = "Application Support/nxnative/\(title)/save"

private func macSnap(cloud: Bool = true, extraDevices: [ManifestDevice] = []) -> Snap {
    Snap(people: [Names.ada, Names.ben], devices: [Names.mac] + extraDevices, cloud: cloud ? [ManifestCloud(id: "c", owner: "ada")] : [])
}

private func hash(_ snap: Snap, _ device: String = "mac", _ path: String = usual) -> String? {
    snap.fingerprint(snap.device(device).mac(path)).hash
}

@Suite struct SaveChoiceTests {
    @Test func aLocalSaveWithNoCloudIsTheSave() throws {
        let snap = macSnap()
        snap.device("mac").macSave(usual, marker: "one")
        let plan = try snap.plan()
        let save = try #require(plan.person("ada").saves.first)
        #expect(plan.person("ada").saves.count == 1)
        #expect(save.title == title)
        #expect(save.chosen?.origin == .device)
        #expect(save.chosen?.verdict == .localOnly)
        #expect(save.chosen?.folders == ["devices/mac/root/Users/ada/Library/\(usual)"])
        #expect(save.chosen?.fingerprint.hash == hash(snap))
        #expect(save.clean == .clean)
        #expect(plan.questions.isEmpty)
    }

    @Test func theCloudCopyWinsWhenOnlyTheCloudChanged() throws {
        let snap = macSnap()
        let tree = snap.device("mac")
        tree.macSave(usual, marker: "old", modified: 1_700_000_000)
        snap.baseline(hash(snap), beside: tree.mac(usual))
        let cloud = snap.cloudCopy("c", marker: "new", modified: 1_700_005_000)
        let save = try #require(try snap.plan().person("ada").saves.first)
        #expect(save.chosen?.origin == .cloud)
        #expect(save.chosen?.fingerprint.hash == cloud.hash)
        #expect(save.chosen?.cloudFile == "cloud/c/\(title)/save.dmsync")
        #expect(save.chosen?.verdict == .cloudNewer)
        #expect(save.alternatives.map(\.copy.origin) == [.device])
    }

    @Test func theLocalSaveWinsWhenOnlyItChanged() throws {
        let snap = macSnap()
        let tree = snap.device("mac")
        let synced = snap.cloudCopy("c", marker: "synced")
        tree.macSave(usual, marker: "changed", modified: 1_700_005_000)
        snap.baseline(synced.hash, beside: tree.mac(usual))
        let plan = try snap.plan()
        let save = try #require(plan.person("ada").saves.first)
        #expect(save.chosen?.origin == .device)
        #expect(save.chosen?.verdict == .localNewer)
        #expect(save.alternatives.map(\.copy.origin) == [.cloud])
        #expect(plan.questions.isEmpty)
    }

    @Test func aSaveChangedOnBothSidesIsAQuestionWithTheNewerAsDefault() throws {
        let snap = macSnap()
        let tree = snap.device("mac")
        tree.macSave(usual, marker: "ancestor")
        let ancestor = hash(snap)
        tree.macSave(usual, marker: "local edit", modified: 1_700_001_000)
        snap.baseline(ancestor, beside: tree.mac(usual))
        let cloud = snap.cloudCopy("c", marker: "cloud edit", modified: 1_700_009_000)
        let plan = try snap.plan()
        let save = try #require(plan.person("ada").saves.first)
        #expect(save.chosen?.fingerprint.hash == cloud.hash)
        #expect(plan.questions(.bothChanged).count == 1)
        #expect(plan.questions(.bothChanged).first?.person == "ada")
        #expect(save.alternatives.count == 1)
    }

    @Test func aCloudCopyThatVanishedIsAQuestionAndKeepsTheLocalSave() throws {
        let snap = macSnap()
        let tree = snap.device("mac")
        tree.macSave(usual, marker: "mine")
        snap.baseline(hash(snap), beside: tree.mac(usual))
        let plan = try snap.plan()
        #expect(plan.person("ada").saves.first?.chosen?.origin == .device)
        #expect(plan.questions(.cloudMissing).count == 1)
    }

    @Test func aDamagedCloudFileIsAQuestionAndKeepsTheLocalSave() throws {
        let snap = macSnap()
        snap.device("mac").macSave(usual, marker: "mine")
        snap.cloud("c").write("\(title)/save.dmsync", "not an archive")
        let plan = try snap.plan()
        #expect(plan.person("ada").saves.first?.chosen?.origin == .device)
        #expect(plan.questions(.cloudUnreadable).count == 1)
    }

    @Test func aSaveThatNeverSyncedAndADifferentCloudCopyIsBothChanged() throws {
        let snap = macSnap()
        snap.device("mac").macSave(usual, marker: "mine", modified: 1_700_000_000)
        snap.cloudCopy("c", marker: "other", modified: 1_700_000_100)
        let plan = try snap.plan()
        #expect(plan.questions(.bothChanged).count == 1)
        #expect(plan.person("ada").saves.count == 1)
    }

    @Test func aDeviceThatIsBehindIsNotASecondCandidate() throws {
        let snap = macSnap(extraDevices: [Names.phone])
        let synced = snap.cloudCopy("c", marker: "v1")
        snap.device("mac").macSave(usual, marker: "v2", modified: 1_700_005_000)
        snap.baseline(synced.hash, beside: snap.device("mac").mac(usual))
        let phone = snap.device("phone")
        phone.save("Documents/games/\(title)/save", marker: "v1")
        snap.baseline(synced.hash, beside: phone.url("Documents/games/\(title)/save"))
        let plan = try snap.plan()
        let save = try #require(plan.person("ada").saves.first)
        #expect(plan.person("ada").saves.count == 1)
        #expect(save.chosen?.fingerprint.hash == hash(snap))
        #expect(plan.questions(.twoCandidateSaves).isEmpty)
    }

    @Test func twoDevicesWithUnrelatedSavesAreTwoCandidates() throws {
        let snap = macSnap(cloud: false, extraDevices: [Names.phone])
        snap.device("mac").macSave(usual, marker: "mac game", modified: 1_700_000_000)
        snap.device("phone").save("Documents/games/\(title)/save", marker: "phone game", modified: 1_700_009_000)
        let plan = try snap.plan()
        let save = try #require(plan.person("ada").saves.first)
        #expect(save.chosen?.source == "phone")
        #expect(save.alternatives.map(\.copy.source) == ["mac"])
        #expect(plan.questions(.twoCandidateSaves).count == 1)
    }

    @Test func identicalCopiesOnTwoDevicesAreOneSave() throws {
        let snap = macSnap(cloud: false, extraDevices: [Names.phone])
        snap.device("mac").macSave(usual, marker: "same")
        snap.device("phone").save("Documents/games/\(title)/save", marker: "same")
        let plan = try snap.plan()
        #expect(plan.person("ada").saves.count == 1)
        #expect(plan.questions.isEmpty)
        #expect(plan.person("ada").saves.first?.alternatives.isEmpty == true)
    }

    @Test func aSaveOnlyInTheCloudIsFoundForItsOwner() throws {
        let snap = macSnap()
        let cloud = snap.cloudCopy("c", marker: "only here")
        let plan = try snap.plan()
        let save = try #require(plan.person("ada").saves.first)
        #expect(save.chosen?.origin == .cloud)
        #expect(save.chosen?.fingerprint.hash == cloud.hash)
    }

    @Test func theKeptBackupsAreListedAsExtras() throws {
        let snap = macSnap()
        let tree = snap.device("mac")
        tree.macSave(usual, marker: "now")
        tree.writeMac("\(usual)-backups/2026-12-01 10.00.00 local/save/slot.dat", "older")
        tree.writeMac("\(usual)-backups/2026-12-02 10.00.00 start/save_device/x", "dev")
        let backups = try #require(try snap.plan().person("ada").saves.first).backups
        #expect(backups.map(\.side).sorted() == ["local", "start"])
        #expect(backups.first { $0.side == "start" }?.hasDeviceSave == true)
    }
}

@Suite struct LetterCaseTests {
    @Test func aLowerCaseTitleFolderIsStillFound() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac, Names.phone])
        let lower = title.lowercased()
        snap.device("mac").macSave("Application Support/nxnative/\(lower)/save", marker: "mac")
        snap.device("mac").writeMac("Application Support/nxnative/\(lower)/env.txt", "DM_QOS_MAP=1\n")
        snap.device("phone").save("Documents/games/\(lower)/save", marker: "mac")
        snap.device("phone").write("Documents/games/\(lower)/cheats/AB.enabled", "Max\n")
        let plan = try snap.plan()
        #expect(plan.person("ada").saves.count == 1)
        #expect(plan.person("ada").saves.first?.clean.status == .notClean)
        #expect(plan.person("ada").settings.dropped.contains { $0.key == "DM_QOS_MAP" })
    }
}
