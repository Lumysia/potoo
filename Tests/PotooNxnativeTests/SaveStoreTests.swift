#if canImport(Darwin)
import Foundation
import NxnativeSaveSync
import PotooInterface
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

struct Shelf {
    static let ana = PersonRef("ana"), bo = PersonRef("bo")

    let root: URL
    let store: SaveStore
    let title = TitleID("0100000000010000")

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-store-\(UUID().uuidString)", isDirectory: true)
        store = SaveStore(places: EngineFolders(root: root.appendingPathComponent("engine"), caches: root.appendingPathComponent("caches")), cloudWait: .seconds(1))
        try FileManager.default.createDirectory(at: titleFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: oldCloud, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: store.places.caches, withIntermediateDirectories: true)
    }

    var titleFolder: URL { store.places.title(title) }
    var oldCloud: URL { root.appendingPathComponent("cloud/\(title.rawValue)", isDirectory: true) }
    var jointFile: URL { oldCloud.appendingPathComponent("save.dmsync") }

    func remove() { try? FileManager.default.removeItem(at: root) }

    func cloud(_ people: [UserSlot: PersonRef]) throws -> SaveCloudPlace {
        guard let owner = people[.primary] else { return SaveCloudPlace(folder: oldCloud, people: people, device: nil) }
        let folder = oldCloud.appendingPathComponent("\(SaveStems.stem(of: owner))/\(title.rawValue)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return SaveCloudPlace(folder: oldCloud, people: people, device: SaveCloudPlace.Device(owner: owner, folder: folder))
    }

    func place(_ text: String, in folder: String, size: String? = nil) throws {
        let folder = titleFolder.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("deep"), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appendingPathComponent("deep/main.dat"))
        if let size { try Data(size.utf8).write(to: URL(fileURLWithPath: folder.path + ".size")) }
    }

    func text(_ folder: String) -> String? {
        try? String(contentsOf: titleFolder.appendingPathComponent("\(folder)/deep/main.dat"), encoding: .utf8)
    }

    func sendTheOldWay() {
        save_sync_people(nil)
        #expect(save_sync_send_user(store.base(of: title).path, title.rawValue, oldCloud.path, 0) == 1)
    }

    @discardableResult
    func leavePull(of theirs: String, over ours: String) throws -> URL {
        try place(ours, in: "save")
        let save = titleFolder.appendingPathComponent("save"), kept = titleFolder.appendingPathComponent("save-backups/2026-01-02 03.04.05 local", isDirectory: true)
        var state = stat()
        #expect(stat(save.path, &state) == 0)
        try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: save, to: kept.appendingPathComponent("save"))
        try place(theirs, in: "save")
        try Data("kept\t\(kept.path)\nfolder\t0\t2\t\(state.st_dev)\t\(state.st_ino)\nfolder\t1\t0\t0\t0\nsize\t0\t0\t0\t0\nsize\t1\t0\t0\t0\n".utf8).write(to: titleFolder.appendingPathComponent("save.pull"))
        return kept
    }

    func restore(_ part: SavePart = .player(.primary), from backup: URL) throws -> SaveVersion {
        try store.restore(of: title, part: part, from: backup)
    }

    func backup(_ text: String) throws -> URL {
        let folder = root.appendingPathComponent("backup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("save/deep"), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appendingPathComponent("save/deep/main.dat"))
        return folder
    }

    func contents(of folder: URL, where keep: (String) -> Bool = { _ in true }) throws -> [String: Data] {
        let names = FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []
        var contents: [String: Data] = [:]
        for name in names where keep(name) {
            var isFolder: ObjCBool = false
            let file = folder.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), !isFolder.boolValue else { continue }
            contents[name] = try Data(contentsOf: file)
        }
        return contents
    }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct SaveStoreTests {
    @Test func aCloudFileNoSaveCanBeReadFromIsReplacedOnlyWhenThePlayerSaidSo() throws {
        let shelf = try Shelf(), mine = SavePart.player(.primary)
        defer { shelf.remove() }
        let cloud = try shelf.cloud([.primary: Shelf.ana])
        try shelf.place("day 1", in: "save")
        #expect(try !shelf.store.report(of: shelf.title, part: mine, cloud: cloud).isCloudDamaged)
        #expect(try shelf.store.send(of: shelf.title, part: mine, cloud: cloud, over: nil))
        let whole = try shelf.store.report(of: shelf.title, part: mine, cloud: cloud)
        #expect(whole.cloud != nil && !whole.isCloudDamaged)

        let file = try shelf.store.cloudFile(of: shelf.title, part: mine, in: cloud)
        try Data(contentsOf: file).dropLast(40).write(to: file)
        let damaged = try shelf.store.report(of: shelf.title, part: mine, cloud: cloud)
        #expect(damaged.cloud == nil && damaged.isCloudDamaged)
        #expect(damaged.local == whole.local)

        let agreed = try #require(damaged.cloudDamage), copy = try shelf.backup("day 2"), later = try shelf.backup("day 3")
        func sent(_ copy: URL) throws -> [Bool] {
            try [shelf.store.send(of: shelf.title, part: mine, cloud: cloud, over: nil), shelf.store.send(copy: copy, of: shelf.title, part: mine, cloud: cloud)]
        }
        try shelf.store.allowSend(of: shelf.title, part: mine, over: nil, damage: nil, in: cloud)
        let half = try Data(contentsOf: file)
        #expect(try sent(copy) == [false, false])
        #expect(try Data(contentsOf: file) == half)

        try shelf.store.allowSend(of: shelf.title, part: mine, over: nil, damage: agreed, in: cloud)
        try half.dropLast(10).write(to: file)
        #expect(try sent(copy) == [false, false])
        #expect(try Data(contentsOf: file) == half.dropLast(10))

        try half.write(to: file)
        #expect(try shelf.store.send(copy: copy, of: shelf.title, part: mine, cloud: cloud))
        let day2 = try shelf.store.report(of: shelf.title, part: mine, cloud: cloud)
        #expect(day2.cloud != nil && day2.cloud?.digest != whole.cloud?.digest)

        try half.write(to: file)
        #expect(try sent(later) == [false, false])
        #expect(try Data(contentsOf: file) == half)
    }

    @Test func aGameWithOnlyADeviceSaveGetsItCopiedAndTheOldOneStays() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try shelf.place("island", in: "save", size: "4096")
        shelf.sendTheOldWay()
        let before = try shelf.contents(of: shelf.titleFolder) { !$0.hasSuffix(".lock") }
        let joint = try #require(try shelf.store.separate(shelf.title, kinds: [.device]))
        #expect(joint.parts[.device]?.digest == joint.digest && joint.parts.count == 1)
        #expect(shelf.text("save_device") == "island")
        #expect(try String(contentsOf: shelf.titleFolder.appendingPathComponent("save_device.size"), encoding: .utf8) == "4096")
        #expect(try shelf.store.report(of: shelf.title, part: .device, cloud: nil).local?.digest == joint.digest)
        #expect(try shelf.contents(of: shelf.titleFolder) { before.keys.contains($0) } == before)
    }

    @Test func separatingAgainLeavesWhatWasPlayedSince() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try shelf.place("island", in: "save")
        _ = try shelf.store.separate(shelf.title, kinds: [.device])
        try shelf.place("island, a week on", in: "save_device")
        _ = try shelf.store.separate(shelf.title, kinds: [.device])
        #expect(shelf.text("save_device") == "island, a week on")
        #expect(shelf.text("save") == "island")
    }

    @Test func aCopyCutShortIsMadeAgain() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try shelf.place("island", in: "save", size: "4096")
        try Data("half".utf8).write(to: shelf.titleFolder.appendingPathComponent("save_device.size"))
        try FileManager.default.createDirectory(at: shelf.titleFolder.appendingPathComponent("save_device.separating"), withIntermediateDirectories: true)
        _ = try shelf.store.separate(shelf.title, kinds: [.device])
        #expect(shelf.text("save_device") == "island")
        #expect(try String(contentsOf: shelf.titleFolder.appendingPathComponent("save_device.size"), encoding: .utf8) == "4096")
        #expect(!FileManager.default.fileExists(atPath: shelf.titleFolder.appendingPathComponent("save_device.separating").path))
    }

    @Test func aGameWithBothSavesKeepsThemWhereTheyAre() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try shelf.place("hers", in: "save")
        try shelf.place("everyone's", in: "save_device")
        shelf.sendTheOldWay()
        let before = try shelf.contents(of: shelf.titleFolder) { !$0.hasSuffix(".lock") }
        let joint = try #require(try shelf.store.separate(shelf.title, kinds: [.player, .device]))
        #expect(Set(joint.parts.keys) == [.player, .device])
        #expect(Set([joint.digest] + joint.parts.values.map(\.digest)).count == 3)
        #expect(try shelf.contents(of: shelf.titleFolder) { before.keys.contains($0) } == before)
    }

    @Test func nothingSavedIsNothingToSeparate() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        #expect(try shelf.store.separate(shelf.title, kinds: [.device]) == nil)
        #expect(try shelf.store.separateCloud(shelf.title, kinds: [.device], from: shelf.oldCloud, slot: .primary, into: try shelf.cloud([.primary: Shelf.ana])) == nil)
        #expect(!FileManager.default.fileExists(atPath: shelf.titleFolder.appendingPathComponent("save_device").path))
    }

    @Test func aSessionThatNeverShowedAFrameCountsWithWhatItStartedFrom() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try shelf.place("before", in: "save")
        let started = try #require(try shelf.store.hash(of: shelf.titleFolder.appendingPathComponent("save")))
        let copy = shelf.titleFolder.appendingPathComponent("save-backups/2026-01-02 03.04.05 start", isDirectory: true)
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: shelf.titleFolder.appendingPathComponent("save"), to: copy.appendingPathComponent("save"))
        try Data("\(started)\t10\n".utf8).write(to: copy.appendingPathComponent(".hash"))
        try shelf.place("half written", in: "save")
        try Data("\(started)\n".utf8).write(to: shelf.titleFolder.appendingPathComponent("save.pending"))
        let joint = try #require(try shelf.store.separate(shelf.title, kinds: [.device]))
        #expect(joint.digest.rawValue == started)
        #expect(shelf.text("save_device") == "before")
        #expect(shelf.text("save") == "half written")
    }

    @Test func aPullThatNeverEndedCountsWithThisDevicesOwn() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try shelf.leavePull(of: "half the cloud's", over: "ours")
        _ = try #require(try shelf.store.separate(shelf.title, kinds: [.device]))
        #expect(shelf.text("save_device") == "ours")
        #expect(shelf.text("save") == "half the cloud's")
    }

    @Test func aRestoredBackupStaysAfterAPullThatNeverEnded() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try shelf.leavePull(of: "half the cloud's", over: "ours")
        let part = SavePart.player(.primary), pull = shelf.titleFolder.appendingPathComponent("save.pull").path
        let ours = try #require(try shelf.store.report(of: shelf.title, part: part, cloud: nil).local)
        #expect(shelf.text("save") == "ours")
        #expect(!FileManager.default.fileExists(atPath: pull))
        let restored = try shelf.restore(part, from: shelf.backup("last week"))
        #expect(restored.digest != ours.digest)
        #expect(shelf.text("save") == "last week")
    }

    @Test func aBackupCanBeRestoredWhenAPullLostThisDevicesSave() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try FileManager.default.removeItem(at: shelf.leavePull(of: "half the cloud's", over: "ours"))
        _ = try shelf.restore(from: shelf.backup("last week"))
        #expect(shelf.text("save") == "last week")
        #expect(!FileManager.default.fileExists(atPath: shelf.titleFolder.appendingPathComponent("save.pull").path))
    }

    @Test func aMissingBackupLeavesTheSaveInPlace() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try shelf.place("ours", in: "save", size: "4096")
        #expect(throws: Reason.notFound.with(["save": "backup"])) { try shelf.store.restore(of: shelf.title, part: .player(.primary), from: shelf.root.appendingPathComponent("gone")) }
        #expect(shelf.text("save") == "ours")
    }

    @Test func contentAndSizeRecordChangeTogetherOrNotAtAll() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try shelf.place("ours", in: "save", size: "4096 1024\n")
        let record = shelf.titleFolder.appendingPathComponent("save.size"), backup = try shelf.backup("last week")
        let backupRecord = backup.appendingPathComponent("save.size")
        try Data("8192 2048\n".utf8).write(to: backupRecord)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: backupRecord.path)
        #expect(throws: Reason.self) { try shelf.restore(from: backup) }
        #expect(shelf.text("save") == "ours")
        #expect(try String(contentsOf: record, encoding: .utf8) == "4096 1024\n")

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: backupRecord.path)
        _ = try shelf.restore(from: backup)
        #expect(shelf.text("save") == "last week")
        #expect(try String(contentsOf: record, encoding: .utf8) == "8192 2048\n")

        _ = try shelf.restore(from: shelf.backup("before sizes"))
        #expect(shelf.text("save") == "before sizes")
        #expect(!FileManager.default.fileExists(atPath: record.path))
    }

    @Test(.enabled(if: getuid() != 0, "root reads any folder")) func aSaveThatCantBeReadIsNotTakenForAnEmptyPlace() throws {
        let shelf = try Shelf()
        let device = shelf.titleFolder.appendingPathComponent("save_device")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: device.path)
            shelf.remove()
        }
        try shelf.place("everyone's", in: "save")
        try shelf.place("the island since", in: "save_device")
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: device.path)
        #expect(throws: Reason.self) { try shelf.store.separate(shelf.title, kinds: [.device]) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: device.path)
        #expect(shelf.text("save_device") == "the island since")
    }

    @Test func theCloudsJointFileIsTakenApartAndStays() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try shelf.place("hers", in: "save", size: "4096")
        try shelf.place("everyone's", in: "save_device")
        shelf.sendTheOldWay()
        let old = try Data(contentsOf: shelf.jointFile), cloud = try shelf.cloud([.primary: Shelf.ana])
        let joint = try #require(try shelf.store.separateCloud(shelf.title, kinds: [.player, .device], from: shelf.oldCloud, slot: .primary, into: cloud))
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: shelf.oldCloud.path).filter { $0.hasSuffix(".dmsync") })
        #expect(names == ["save.dmsync", "\(SaveStems.stem(of: Shelf.ana)).dmsync"])
        #expect(try Data(contentsOf: shelf.jointFile) == old)
        let here = try #require(try shelf.store.separate(shelf.title, kinds: [.player, .device]))
        #expect(here == joint)
        for part in [SavePart.player(.primary), .device] {
            let report = try shelf.store.report(of: shelf.title, part: part, cloud: cloud)
            #expect(report.cloud?.digest == report.local?.digest && report.cloud != nil)
        }
    }

    @Test func aDeviceSaveInTheCloudKeepsItsDigest() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try shelf.place("island", in: "save", size: "4096")
        shelf.sendTheOldWay()
        let cloud = try shelf.cloud([.primary: Shelf.ana])
        let joint = try #require(try shelf.store.separateCloud(shelf.title, kinds: [.device], from: shelf.oldCloud, slot: .primary, into: cloud))
        _ = try shelf.store.separate(shelf.title, kinds: [.device])
        let report = try shelf.store.report(of: shelf.title, part: .device, cloud: cloud)
        #expect(report.cloud?.digest == joint.digest && report.local?.digest == joint.digest)
    }

    @Test func aNewerCloudSaveIsNeverReplacedByTheOldOne() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try shelf.place("island", in: "save")
        shelf.sendTheOldWay()
        let cloud = try shelf.cloud([.primary: Shelf.ana])
        _ = try shelf.store.separateCloud(shelf.title, kinds: [.device], from: shelf.oldCloud, slot: .primary, into: cloud)
        _ = try shelf.store.separate(shelf.title, kinds: [.device])
        #expect(try shelf.store.send(of: shelf.title, part: .device, cloud: cloud, over: nil))
        try shelf.place("island, a week on", in: "save_device")
        #expect(try shelf.store.send(of: shelf.title, part: .device, cloud: cloud, over: nil))
        let newer = try #require(try shelf.store.report(of: shelf.title, part: .device, cloud: cloud).cloud)
        _ = try shelf.store.separateCloud(shelf.title, kinds: [.device], from: shelf.oldCloud, slot: .primary, into: cloud)
        #expect(try shelf.store.report(of: shelf.title, part: .device, cloud: cloud).cloud?.digest == newer.digest)
    }

    @Test func aClaimedDeviceSaveIsCopiedOnceAndTheOldOneStays() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        let part = SavePart.device, unowned = SaveCloudPlace(folder: shelf.oldCloud, people: [:], device: SaveCloudPlace.Device(owner: Shelf.ana, folder: shelf.oldCloud))
        try shelf.place("island", in: "save_device")
        #expect(try shelf.store.send(of: shelf.title, part: part, cloud: unowned, over: nil))
        let file = shelf.oldCloud.appendingPathComponent("device.dmsync"), old = try Data(contentsOf: file)
        let ana = try shelf.cloud([.primary: Shelf.ana]), bo = try shelf.cloud([.primary: Shelf.bo])
        try shelf.store.claimDevice(shelf.title, from: shelf.oldCloud, into: ana)
        let claimed = try shelf.store.report(of: shelf.title, part: part, cloud: ana)
        #expect(claimed.cloud?.digest == claimed.local?.digest && claimed.cloud != nil)
        #expect(try shelf.store.report(of: shelf.title, part: part, cloud: bo).cloud == nil)

        try shelf.place("island, a week on", in: "save_device")
        try shelf.store.allowSend(of: shelf.title, part: part, over: claimed.cloud?.digest, damage: nil, in: ana)
        #expect(try shelf.store.send(of: shelf.title, part: part, cloud: ana, over: nil))
        let newer = try #require(try shelf.store.report(of: shelf.title, part: part, cloud: ana).cloud)
        #expect(newer.digest != claimed.cloud?.digest)
        try shelf.store.claimDevice(shelf.title, from: shelf.oldCloud, into: ana)
        #expect(try shelf.store.report(of: shelf.title, part: part, cloud: ana).cloud?.digest == newer.digest)
        #expect(try Data(contentsOf: file) == old)
    }

    @Test func eachPlayersDeviceSaveComesBackAndGoesOnlyToTheirCloud() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        let part = SavePart.device, title = shelf.title, store = shelf.store
        let ana = try shelf.cloud([.primary: Shelf.ana]), bo = try shelf.cloud([.primary: Shelf.bo])
        try shelf.place("ana's", in: "save_device", size: "7")
        #expect(try store.holdsDevice(title, for: Shelf.ana, first: Shelf.ana))
        try store.allowSend(of: title, part: part, over: nil, damage: nil, in: ana)
        #expect(try store.send(of: title, part: part, cloud: ana, over: nil))

        #expect(try !store.holdsDevice(title, for: Shelf.bo, first: Shelf.ana))
        try store.holdDevice(title, for: Shelf.bo, first: Shelf.ana)
        #expect(try store.report(of: title, part: part, cloud: bo).local == nil)
        #expect(try store.report(of: title, part: part, cloud: bo).cloud == nil)
        try shelf.place("bo's", in: "save_device")
        #expect(try store.send(of: title, part: part, cloud: bo, over: nil))

        try store.holdDevice(title, for: Shelf.ana, first: Shelf.ana)
        #expect(shelf.text("save_device") == "ana's")
        #expect(try String(contentsOf: shelf.titleFolder.appendingPathComponent("save_device.size"), encoding: .utf8) == "7")
        let back = try store.report(of: title, part: part, cloud: ana)
        #expect(back.local != nil && back.local?.digest == back.cloud?.digest)
        try shelf.place("ana's next", in: "save_device")
        #expect(try store.send(of: title, part: part, cloud: ana, over: nil))
        try store.holdDevice(title, for: Shelf.bo, first: Shelf.ana)
        let other = try store.report(of: title, part: part, cloud: bo)
        #expect(shelf.text("save_device") == "bo's")
        #expect(other.local != nil && other.local?.digest == other.cloud?.digest)
    }

    @Test func theOldJointSaveIsNeverGivenToASecondHolder() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try shelf.place("ana's", in: "save")
        _ = try shelf.store.separate(shelf.title, kinds: [.device])
        try shelf.store.holdDevice(shelf.title, for: Shelf.bo, first: Shelf.ana)
        _ = try shelf.store.separate(shelf.title, kinds: [.device])
        #expect(shelf.text("save_device") == nil)
        try shelf.store.holdDevice(shelf.title, for: Shelf.ana, first: Shelf.ana)
        #expect(shelf.text("save_device") == "ana's")
    }

    @Test func twoPlayersSendAndTakeBackTheirOwn() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        let second = UserSlot.allCases[1], cloud = try shelf.cloud([.primary: Shelf.ana, second: Shelf.bo])
        try shelf.place("ana's", in: "save")
        try shelf.place("bo's", in: "save_user2")
        for part in [SavePart.player(.primary), .player(second)] { #expect(try shelf.store.send(of: shelf.title, part: part, cloud: cloud, over: nil)) }
        for (part, folder, text) in [(SavePart.player(.primary), "save", "ana's"), (.player(second), "save_user2", "bo's")] {
            let copy = shelf.root.appendingPathComponent("copy-\(folder)", isDirectory: true)
            let digest = try #require(try shelf.store.report(of: shelf.title, part: part, cloud: cloud).cloud).digest
            #expect(throws: Reason.cloudChanged) { try shelf.store.exportCloud(of: shelf.title, part: part, cloud: cloud, expecting: "another", to: shelf.root.appendingPathComponent("changed-\(folder)")) }
            try shelf.store.exportCloud(of: shelf.title, part: part, cloud: cloud, expecting: digest, to: copy)
            try shelf.place("lost", in: folder)
            _ = try shelf.store.restore(of: shelf.title, part: part, from: copy)
            #expect(shelf.text(folder) == text)
        }
    }

    @Test func onlyTheCloudCopyThisDeviceLeftIsReplaced() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        let part = SavePart.player(.primary), cloud = try shelf.cloud([.primary: Shelf.ana]), file = try shelf.store.cloudFile(of: shelf.title, part: part, in: cloud)
        func report() throws -> SaveReport { try shelf.store.report(of: shelf.title, part: part, cloud: cloud) }
        try shelf.place("day 1", in: "save")
        #expect(try report().agreed == nil)
        #expect(try shelf.store.send(of: shelf.title, part: part, cloud: cloud, over: nil))
        let first = try Data(contentsOf: file), older = try report()
        #expect(older.agreed != nil && older.agreed == older.cloud?.digest)
        try shelf.place("day 2", in: "save")
        #expect(try report().agreed == older.agreed)
        #expect(try shelf.store.send(of: shelf.title, part: part, cloud: cloud, over: nil))
        let newer = try report()
        #expect(newer.agreed == newer.local?.digest && newer.agreed != older.agreed)

        try first.write(to: file)
        let note = try Data(contentsOf: shelf.titleFolder.appendingPathComponent("save.sync"))
        for text in ["day 2", "day 3"] {
            try shelf.place(text, in: "save")
            #expect(try !shelf.store.send(of: shelf.title, part: part, cloud: cloud, over: nil))
            #expect(try report().cloud?.digest == older.cloud?.digest)
            #expect(try report().agreed == newer.agreed)
        }
        #expect(try Data(contentsOf: shelf.titleFolder.appendingPathComponent("save.sync")) == note)
        #expect(try shelf.store.report(of: shelf.title, part: part, cloud: try shelf.cloud([.primary: Shelf.bo])).agreed == nil)
    }

    @Test func aSaveMissingFromTheCloudIsNotTakenForSent() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        let part = SavePart.player(.primary), cloud = try shelf.cloud([.primary: Shelf.ana]), file = try shelf.store.cloudFile(of: shelf.title, part: part, in: cloud)
        try shelf.place("day 1", in: "save")
        #expect(try shelf.store.send(of: shelf.title, part: part, cloud: cloud, over: nil))
        try FileManager.default.removeItem(at: file)
        #expect(try !shelf.store.send(of: shelf.title, part: part, cloud: cloud, over: nil))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test(arguments: [SavePart.player(.primary), .device]) func aCloudFolderThatIsGoneIsNeitherMadeAgainNorEmpty(part: SavePart) throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        let cloud = try shelf.cloud([.primary: Shelf.ana]), copy = shelf.root.appendingPathComponent("copy", isDirectory: true)
        try shelf.place("day 1", in: part == .device ? "save_device" : "save")
        try shelf.store.exportLocal(of: shelf.title, part: part, to: copy)
        try FileManager.default.removeItem(at: shelf.root.appendingPathComponent("cloud"))
        #expect(throws: Reason.self) { try shelf.store.send(of: shelf.title, part: part, cloud: cloud, over: nil) }
        #expect(throws: Reason.self) { try shelf.store.send(copy: copy, of: shelf.title, part: part, cloud: cloud) }
        #expect(throws: Reason.self) { try shelf.store.report(of: shelf.title, part: part, cloud: cloud) }
        #expect(!FileManager.default.fileExists(atPath: shelf.root.appendingPathComponent("cloud").path))
    }

    @Test func aBackupIsTakenApart() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try shelf.place("hers", in: "save")
        try shelf.place("everyone's", in: "save_device")
        let into = shelf.root.appendingPathComponent("apart", isDirectory: true)
        let joint = try #require(try shelf.store.separateCopy(shelf.titleFolder, kinds: [.player, .device], into: into))
        #expect(joint == (try shelf.store.separate(shelf.title, kinds: [.player, .device])))
        #expect(try String(contentsOf: into.appendingPathComponent("player/save/deep/main.dat"), encoding: .utf8) == "hers")
        #expect(try String(contentsOf: into.appendingPathComponent("device/save/deep/main.dat"), encoding: .utf8) == "everyone's")
    }

    @Test func erasingOnePlayersSaveLeavesTheOthers() throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        for folder in ["save", "save_user2", "save_device"] { try shelf.place(folder, in: folder, size: "1") }
        try shelf.store.erase(shelf.title, part: .player(.primary))
        #expect(shelf.text("save") == nil && !FileManager.default.fileExists(atPath: shelf.titleFolder.appendingPathComponent("save.size").path))
        #expect(shelf.text("save_user2") == "save_user2" && shelf.text("save_device") == "save_device")
    }

    @Test func aFolderIsTriedOutWithoutLeavingAnything() throws {
        let shelf = try Shelf(), folder = shelf.root.appendingPathComponent("picked", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try shelf.store.tryOut(folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        #expect { try shelf.store.tryOut(folder) } throws: { ($0 as? Reason)?.code == Reason.saveFolderUnfit.code }
    }
}
#endif
