import Foundation
import Testing
@testable import PotooConvert

private let title = Names.title
private let gameID = "11111111-2222-3333-4444-555555555555"

private func library(_ games: [[String: Any]], folders: [String] = []) -> String {
    String(decoding: jsonData(["games": games, "folders": folders]), as: UTF8.self)
}

@Suite struct LibraryPlanTests {
    @Test func customNamesArtworkAndModsAreCarried() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac, Names.phone])
        let tree = snap.device("mac")
        tree.writeMac("Application Support/NS Port Builder/library.json", library([[
            "id": gameID, "titleID": title, "name": "Original", "customName": "My Name", "mods": ["Hard Mode", "Retexture"],
            "inputs": ["base": ["/games/base.nsp"], "update": ["/games/update.nsp"], "dlc": []],
            "artwork": ["hero": ["source": ["kind": "imported", "file": "pic.jpg"], "focus": ["x": 0.25, "y": 0.75]], "thumbnail": ["source": ["kind": "banner"]]],
            "lastPlayed": 786_000_000,
        ]]))
        tree.writeMac("Application Support/NS Port Builder/artwork/custom/\(gameID)/pic.jpg", "jpeg")
        snap.device("phone").write("Documents/Banners/\(title)/custom.jpg", "cover")
        snap.device("phone").write("Documents/games/\(title)/mods/Phone Mod/romfs/a", "x")
        let entry = try #require(try snap.plan().person("ada").library.first)
        #expect(entry.title == title)
        #expect(entry.name == "Original")
        #expect(entry.customName == "My Name")
        #expect(entry.mods == ["Hard Mode", "Phone Mod", "Retexture"])
        #expect(entry.sourcePackages == ["base": ["/games/base.nsp"], "update": ["/games/update.nsp"]])
        #expect(entry.seenOn == ["mac", "phone"])
        let hero = try #require(entry.artwork.first { $0.slot == "hero" })
        #expect(hero.file == "devices/mac/root/Users/ada/Library/Application Support/NS Port Builder/artwork/custom/\(gameID)/pic.jpg")
        #expect(hero.present)
        #expect(hero.focusX == 0.25 && hero.focusY == 0.75)
        #expect(entry.artwork.contains { $0.slot == "cover" && $0.device == "phone" })
        #expect(!entry.artwork.contains { $0.slot == "thumbnail" })
        #expect(entry.lastPlayed == Date(timeIntervalSinceReferenceDate: 786_000_000))
    }

    @Test func aMissingArtworkFileIsMarkedNotPresent() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac])
        snap.device("mac").writeMac("Application Support/NS Port Builder/library.json", library([["id": gameID, "titleID": title, "name": "G", "artwork": ["hero": ["source": ["kind": "imported", "file": "gone.jpg"]]]]]))
        #expect(try snap.plan().person("ada").library.first?.artwork.first?.present == false)
    }

    @Test func aGameWithNothingSpecialStillListsTheTitle() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac])
        snap.device("mac").writeMac("Application Support/NS Port Builder/library.json", library([["id": gameID, "titleID": title.lowercased(), "name": "Plain"]]))
        let entry = try #require(try snap.plan().person("ada").library.first)
        #expect(entry.title == title)
        #expect(entry.customName == nil)
        #expect(entry.artwork.isEmpty && entry.mods.isEmpty)
    }

    @Test func aBareArrayLibraryFromAnOldAppStillLoads() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac])
        snap.device("mac").writeMac("Application Support/NS Port Builder/library.json", String(decoding: jsonData([["id": gameID, "titleID": title, "name": "Old"]]), as: UTF8.self))
        #expect(try snap.plan().person("ada").library.map(\.name) == ["Old"])
    }

    @Test func anUnreadableLibraryIsANote() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac])
        snap.device("mac").writeMac("Application Support/NS Port Builder/library.json", "{ not json")
        let plan = try snap.plan()
        #expect(plan.notes.contains { $0.message.contains("library.json") })
        #expect(plan.person("ada").library.isEmpty)
    }
}

@Suite struct ConsoleUserTests {
    @Test func theDeviceIdAndEachPlayersLowHalfAreListedPerDevice() throws {
        let snap = Snap(people: [Names.ada, Names.ben], devices: [Names.mac, Names.phone])
        let tree = snap.device("mac")
        tree.writeMac("Application Support/NX2Apple/device-uid", "00112233AABBCCDD\n")
        tree.macSave("Application Support/nxnative/\(title)/save", marker: "a")
        tree.macSave("Application Support/nxnative/\(title)/save_user3", marker: "b")
        tree.macPlist("io.github.lumysia.nx2apple-online", ["players.list": jsonData([["id": "kit", "name": "Kit", "slot": 3]])])
        snap.update { $0.devices[0].profiles = ["kit": "ben"] }
        snap.device("phone").write("Library/Application Support/NX2Apple/device-uid", "not hex")
        let plan = try snap.plan()
        let ada = plan.person("ada").consoleUsers
        #expect(ada.devices.map(\.device) == ["mac", "phone"])
        #expect(ada.devices[0].high == "00112233aabbccdd")
        #expect(ada.devices[0].players.map(\.slot) == [1])
        #expect(ada.devices[0].players.first?.low == "78626c0000000001")
        #expect(ada.devices[1].found == false && ada.devices[1].high == nil)
        let ben = plan.person("ben").consoleUsers
        #expect(ben.devices.map(\.device) == ["mac"])
        #expect(ben.devices[0].players.first?.low == "78626c0000000003")
    }

    @Test func aSharedIdFileInTheCloudBelongsToTheProfileItIsNamedFor() throws {
        let snap = Snap(people: [Names.ada, Names.ben], devices: [Names.mac], cloud: [ManifestCloud(id: "c", owner: "ada")])
        let stem = PlayerProfiles.cloudStem(person: "burrow-ada")
        snap.cloud("c").write("\(title)/\(stem).uid", "00112233aabbccdd78626c0000000001\n")
        snap.cloud("c").write("\(title)/\(PlayerProfiles.cloudStem(person: "burrow-ben")).uid", "00000000000000000000000000000000\n")
        let ada = try snap.plan().person("ada").consoleUsers
        #expect(ada.sharedIDs == [SharedConsoleID(title: title, cloud: "c", stem: stem, high: "00112233aabbccdd", low: "78626c0000000001")])
        #expect(try snap.plan().person("ben").consoleUsers.sharedIDs.isEmpty)
    }
}

@Suite struct ManifestTests {
    private func failure(_ change: (inout SnapshotManifest) -> Void) throws -> String? {
        let snap = Snap(people: [Names.ada], devices: [Names.mac], cloud: [ManifestCloud(id: "c", owner: "ada")])
        snap.update(change)
        do { _ = try snap.plan(); return nil } catch { return "\(error)" }
    }

    @Test func aGoodManifestPlans() throws {
        #expect(try failure { _ in } == nil)
    }

    @Test func eachMistakeIsNamed() throws {
        #expect(try failure { $0.format = 2 }?.contains("format") == true)
        #expect(try failure { $0.devices.append(Names.mac) }?.contains("appears twice") == true)
        #expect(try failure { $0.devices[0].owner = "zed" }?.contains("unknown person zed") == true)
        #expect(try failure { $0.devices[0].home = nil }?.contains("home") == true)
        #expect(try failure { $0.cloud[0].owner = "zed" }?.contains("cloud folder c") == true)
        #expect(try failure { $0.timeZone = "Mars/Base" }?.contains("time zone") == true)
        #expect(try failure { $0.devices[0].profiles = ["x": "zed"] }?.contains("unknown person") == true)
        #expect(try failure { $0.people[0].id = "a/b" }?.contains("plain name") == true)
    }

    @Test func aFolderWithoutAManifestIsNotASnapshot() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("not-a-snapshot-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: ConvertError.missingSnapshot(folder.path)) { try Converter.plan(snapshotAt: folder) }
    }

    @Test func aBrokenManifestIsNamed() throws {
        let snap = Snap()
        try Data("{ nope".utf8).write(to: snap.root.appendingPathComponent("manifest.json"))
        #expect(throws: ConvertError.self) { try snap.plan() }
    }

    @Test func theLayoutGuideNamesEveryFolderTheReaderUses() {
        for word in [SnapshotLayout.manifestName, SnapshotLayout.devicesFolder, SnapshotLayout.macRoot, SnapshotLayout.iosContainer, SnapshotLayout.launcherFolder, SnapshotLayout.cloudFolder, SnapshotLayout.catalogueFolder] {
            #expect(SnapshotLayout.guide.contains(word))
        }
    }
}

@Suite struct PlanOutputTests {
    @Test func aPlanSurvivesJSON() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac, Names.phone], cloud: [ManifestCloud(id: "c", owner: "ada")])
        snap.device("mac").macSave("Application Support/nxnative/\(title)/save", marker: "x")
        snap.cloudCopy("c", marker: "y")
        snap.device("mac").macPlist("io.github.lumysia.nx2apple-online", ["returnAfterPlay": false])
        snap.device("mac").writeMac("Application Support/NS Port Builder/play-sessions.json", String(decoding: jsonData(["schema": 1, "games": [title: ["seconds": 60, "dailySeconds": ["2026-12-01": 60]]]]), as: UTF8.self))
        let plan = try snap.plan()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let again = try decoder.decode(ConversionPlan.self, from: encoder.encode(plan))
        #expect(again == plan)
    }

    @Test func theSummaryNamesSavesQuestionsAndTheHashCheck() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac], cloud: [ManifestCloud(id: "c", owner: "ada")])
        let tree = snap.device("mac")
        tree.macSave("Application Support/nxnative/\(title)/save", marker: "x")
        snap.baseline(snap.fingerprint(tree.mac("Application Support/nxnative/\(title)/save")).hash, beside: tree.mac("Application Support/nxnative/\(title)/save"))
        let text = PlanSummary.render(try snap.plan())
        #expect(text.contains("== Ada (ada) =="))
        #expect(text.contains(title))
        #expect(text.contains("clean: clean"))
        #expect(text.contains("Questions ("))
        #expect(text.contains("Hash check: 1 of 1"))
    }
}
