import Foundation
import Testing
@testable import PotooConvert

private func goldenTree(_ snap: Snap) -> URL {
    let tree = snap.device("mac")
    let root = tree.url("golden")
    tree.write("golden/save/a.txt", "hello", modified: 1_700_000_000)
    tree.write("golden/save/sub/b.bin", bytes: Array(0...255), modified: 1_700_000_000)
    tree.write("golden/save/Zed.txt", "z", modified: 1_700_000_500)
    tree.write("golden/save_device/d.dat", "device", modified: 1_700_000_000)
    tree.write("golden/save.size", "268435456   16777216 \n", modified: 1_700_000_000)
    return root.appendingPathComponent("save")
}

private let goldenHash = "a15ee2362734a74e0c7a9a713e4d7d95"

private func fixture(_ name: String) -> URL {
    Bundle.module.resourceURL!.appendingPathComponent("Fixtures/\(name)")
}

@Suite struct SavePackerTests {
    @Test func hashMatchesTheIndependentlyComputedValue() throws {
        let snap = Snap(devices: [Names.mac])
        let save = goldenTree(snap)
        let fingerprint = try SavePacker.fingerprint(of: LocalSaveFolders(base: save, includesDeviceSave: true))
        #expect(fingerprint.hash == goldenHash)
        #expect(fingerprint.files == 4)
        #expect(fingerprint.bytes == 5 + 256 + 1 + 6)
        #expect(fingerprint.saved == Date(timeIntervalSince1970: 1_700_000_500))
    }

    @Test func goldenCloudFileReadsAndAgreesWithTheLocalHash() {
        let file = CloudArchive.inspect(fixture("golden.dmsync"), relativePath: "golden.dmsync")
        #expect(file.state == .readable)
        #expect(file.hash == goldenHash)
        #expect(file.title == "0100ABCD00000000")
        #expect(file.device == "Mac16,1")
        #expect(file.entries == 6)
        #expect(file.files == 4)
        #expect(file.bytes == 5 + 256 + 1 + 6)
        #expect(file.saved == Date(timeIntervalSince1970: 1_700_000_500))
    }

    @Test func theDeviceSaveCountsOnlyForTheFirstSlot() throws {
        let snap = Snap(devices: [Names.mac])
        let tree = snap.device("mac")
        tree.write("s/save/f", "x")
        tree.write("s/save_device/f", "y")
        let base = tree.url("s/save")
        let withDevice = try SavePacker.fingerprint(of: LocalSaveFolders(base: base, includesDeviceSave: true))
        let without = try SavePacker.fingerprint(of: LocalSaveFolders(base: base, includesDeviceSave: false))
        #expect(withDevice.hash != without.hash)
        #expect(withDevice.files == 2)
        #expect(without.files == 1)
    }

    @Test func datesFinderFilesAndLinksDoNotChangeTheHash() throws {
        let snap = Snap(devices: [Names.mac])
        let tree = snap.device("mac")
        tree.write("a/save/f.txt", "same", modified: 1_700_000_000)
        tree.write("b/save/f.txt", "same", modified: 1_800_000_000)
        tree.write("b/save/.DS_Store", "finder")
        try FileManager.default.createSymbolicLink(atPath: tree.url("b/save/link").path, withDestinationPath: "f.txt")
        let a = try SavePacker.fingerprint(of: LocalSaveFolders(base: tree.url("a/save"), includesDeviceSave: false))
        let b = try SavePacker.fingerprint(of: LocalSaveFolders(base: tree.url("b/save"), includesDeviceSave: false))
        #expect(a.hash == b.hash)
        #expect(a.hash != nil)
        #expect(a.saved != b.saved)
    }

    @Test func contentsAndNamesChangeTheHash() throws {
        let snap = Snap(devices: [Names.mac])
        let tree = snap.device("mac")
        tree.write("a/save/f.txt", "one")
        tree.write("b/save/f.txt", "two")
        tree.write("c/save/g.txt", "one")
        let hashes = try ["a", "b", "c"].map { try SavePacker.fingerprint(of: LocalSaveFolders(base: tree.url("\($0)/save"), includesDeviceSave: false)).hash }
        #expect(Set(hashes).count == 3)
    }

    @Test func aFolderWithoutFilesIsNoSave() throws {
        let snap = Snap(devices: [Names.mac])
        let tree = snap.device("mac")
        tree.directory("a/save/empty")
        tree.write("a/save.size", "100 1\n")
        let fingerprint = try SavePacker.fingerprint(of: LocalSaveFolders(base: tree.url("a/save"), includesDeviceSave: true))
        #expect(fingerprint.isEmpty)
        #expect(fingerprint.hash == nil)
    }

    @Test func aMalformedSizeRecordIsLeftOut() throws {
        let snap = Snap(devices: [Names.mac])
        let tree = snap.device("mac")
        tree.write("a/save/f", "x")
        tree.write("b/save/f", "x")
        tree.write("b/save.size", "not a record")
        tree.write("c/save/f", "x")
        tree.write("c/save.size", "100 1\n")
        let hashes = try ["a", "b", "c"].map { try SavePacker.fingerprint(of: LocalSaveFolders(base: tree.url("\($0)/save"), includesDeviceSave: false)).hash }
        #expect(hashes[0] == hashes[1])
        #expect(hashes[0] != hashes[2])
    }
}

@Suite struct CloudArchiveTests {
    private func packed(_ snap: Snap, mutate: (inout Data) -> Void = { _ in }) throws -> CloudSaveFile {
        let tree = snap.device("mac")
        tree.write("s/save/a.dat", "alpha", modified: 1_700_000_000)
        tree.write("s/save_device/d.dat", "dev", modified: 1_700_000_100)
        let file = snap.cloud("c").url("\(Names.title)/save.dmsync")
        try DMSyncWriter.write(save: tree.url("s/save"), title: Names.title, to: file)
        var data = try Data(contentsOf: file)
        mutate(&data)
        try data.write(to: file)
        return CloudArchive.inspect(file, relativePath: "cloud/c/save.dmsync")
    }

    @Test func aWellFormedFileIsReadable() throws {
        let file = try packed(Snap(devices: [Names.mac]))
        #expect(file.state == .readable)
        #expect(file.hash?.count == 32)
    }

    @Test func aFlippedByteIsDamaged() throws {
        let file = try packed(Snap(devices: [Names.mac])) { $0[$0.count - 12] ^= 0x01 }
        guard case .damaged = file.state else { Issue.record("expected damaged, got \(file.state)"); return }
    }

    @Test func aCutOffFileIsDamaged() throws {
        let file = try packed(Snap(devices: [Names.mac])) { $0.removeLast(20) }
        guard case .damaged = file.state else { Issue.record("expected damaged, got \(file.state)"); return }
    }

    @Test func aByteAfterTheEndMarkerIsDamaged() throws {
        let file = try packed(Snap(devices: [Names.mac])) { $0.append(0) }
        guard case .damaged = file.state else { Issue.record("expected damaged, got \(file.state)"); return }
    }

    @Test func anotherVersionIsNewerFormatNotDamaged() throws {
        let file = try packed(Snap(devices: [Names.mac])) { $0[8] = 2 }
        #expect(file.state == .newerFormat(version: 2))
    }

    @Test func notAnArchiveIsDamaged() throws {
        let snap = Snap(devices: [Names.mac])
        let url = snap.cloud("c").write("x/save.dmsync", "plain text")
        guard case .damaged = CloudArchive.inspect(url, relativePath: "x").state else { Issue.record("expected damaged"); return }
    }

    @Test func anICloudPlaceholderIsNotDownloaded() {
        let snap = Snap(devices: [Names.mac])
        snap.cloud("c").write("\(Names.title)/.save.dmsync.icloud", "")
        let url = snap.cloud("c").url("\(Names.title)/save.dmsync")
        #expect(CloudArchive.inspect(url, relativePath: "x").state == .notDownloaded)
    }
}

@Suite struct SaveDecisionTests {
    @Test(arguments: [
        (nil as String?, nil as String?, nil as String?, SaveVerdict.noSave),
        ("a", nil, nil, .localOnly),
        ("a", "a", nil, .cloudMissing),
        ("a", "a", "a", .same),
        ("a", nil, "a", .same),
        (nil, nil, "c", .cloudNewer),
        ("a", "a", "c", .cloudNewer),
        ("a", "c", "c", .localNewer),
        ("a", "b", "c", .bothChanged),
        ("a", nil, "c", .bothChanged),
    ])
    func theEnginesThreeWayRule(local: String?, base: String?, cloud: String?, expected: SaveVerdict) {
        #expect(SaveDecision.decide(local: local, base: base, cloud: cloud, cloudReadable: true) == expected)
    }

    @Test func anUnreadableCloudFileAsksFirst() {
        #expect(SaveDecision.decide(local: "a", base: "a", cloud: "c", cloudReadable: false) == .cloudUnreadable)
    }

    @Test func theBaselineIsTheLastValidLine() {
        let text = "# comment\nbase\t" + String(repeating: "a", count: 32) + "\nbase\tnothex\nbase\t" + String(repeating: "b", count: 32) + "\n"
        #expect(SaveDecision.baseline(from: text) == String(repeating: "b", count: 32))
        #expect(SaveDecision.baseline(from: "base\t\n") == nil)
        #expect(SaveDecision.baseline(from: nil) == nil)
    }
}
