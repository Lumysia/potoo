import Foundation
import Testing
@testable import PotooConvert

private let title = Names.title
private let usual = "Application Support/nxnative/\(title)/save"
private let launcherDomain = "io.github.lumysia.nx2apple-online"

private func players(_ items: [[String: Any]]) -> Data { jsonData(items) }

private func twoPeopleOnOneMac() -> Snap {
    Snap(people: [Names.ada, Names.ben], devices: [Names.mac], cloud: [ManifestCloud(id: "c", owner: "ada")])
}

@Suite struct PlayerTests {
    @Test func aProfileWithNoPersonIsAQuestionAndItsSaveIsNotAssigned() throws {
        let snap = twoPeopleOnOneMac()
        let tree = snap.device("mac")
        tree.macSave(usual, marker: "ada")
        tree.macSave(usual + "_user2", marker: "second player")
        tree.macPlist(launcherDomain, ["players.list": players([["id": "default", "name": "", "slot": 1], ["id": "pat", "name": "Pat", "slot": 2]])])
        let plan = try snap.plan()
        #expect(plan.person("ada").saves.count == 1)
        #expect(plan.unassigned.saves.count == 1)
        #expect(plan.unassigned.saves.first?.player.slot == 2)
        #expect(plan.questions(.profileNotTiedToPerson).count == 1)
    }

    @Test func theManifestCanTieAProfileToAPerson() throws {
        let snap = twoPeopleOnOneMac()
        snap.update { $0.devices[0].profiles = ["pat": "ben"] }
        let tree = snap.device("mac")
        tree.macSave(usual + "_user2", marker: "second player")
        tree.macPlist(launcherDomain, ["players.list": players([["id": "pat", "name": "Pat", "slot": 2]])])
        let plan = try snap.plan()
        #expect(plan.person("ben").saves.count == 1)
        #expect(plan.person("ben").saves.first?.player.slot == 2)
        #expect(plan.unassigned.saves.isEmpty)
        #expect(plan.questions.isEmpty)
    }

    @Test func anOnlineProfileIsTiedThroughItsBurrowPerson() throws {
        let snap = twoPeopleOnOneMac()
        let tree = snap.device("mac")
        tree.macSave(usual + "_user2", marker: "ben's")
        tree.macPlist(launcherDomain, [
            "players.list": players([["id": "ben", "name": "Ben", "slot": 2]]),
            "profiles.online": jsonData(["ben": ["mode": "online", "person": "burrow-ben"]]),
        ])
        let plan = try snap.plan()
        #expect(plan.person("ben").saves.count == 1)
        #expect(plan.person("ada").saves.isEmpty)
    }

    @Test func aSaveInASlotNobodyHoldsIsAQuestion() throws {
        let snap = twoPeopleOnOneMac()
        snap.device("mac").macSave(usual + "_user3", marker: "left behind")
        let plan = try snap.plan()
        #expect(plan.unassigned.saves.count == 1)
        #expect(plan.questions(.slotWithoutProfile).count == 1)
    }

    @Test func aSlotNicknameThatDisagreesWithTheCurrentPlayerIsAQuestion() throws {
        let snap = twoPeopleOnOneMac()
        snap.update { $0.devices[0].profiles = ["ben": "ben"] }
        let tree = snap.device("mac")
        tree.macSave(usual + "_user2", marker: "someone's")
        tree.writeMac(usual + ".users", "nxnative-users-2 3\nname 2 Old Player\n")
        tree.macPlist(launcherDomain, ["players.list": players([["id": "ben", "name": "Ben", "slot": 2]])])
        let plan = try snap.plan()
        #expect(plan.questions(.slotReused).count == 1)
        #expect(plan.person("ben").saves.first?.player.nickname == "Old Player")
    }

    @Test func anotherPersonsOnlineProfileOnASharedDeviceIsNormal() throws {
        let snap = twoPeopleOnOneMac()
        snap.device("mac").macSave(usual + "_user2", marker: "ben's")
        snap.device("mac").macPlist(launcherDomain, [
            "players.list": players([["id": "ben", "name": "Ben", "slot": 2]]),
            "profiles.online": jsonData(["ben": ["mode": "online", "person": "burrow-ben"]]),
        ])
        #expect(try snap.plan().questions.isEmpty)
    }

    @Test func aDefaultPlayerWhoIsOnlineAsSomeoneElseIsFlagged() throws {
        let snap = twoPeopleOnOneMac()
        snap.device("mac").macSave(usual, marker: "x")
        snap.device("mac").macPlist(launcherDomain, ["profiles.online": jsonData(["default": ["mode": "online", "person": "burrow-ben"]])])
        let plan = try snap.plan()
        #expect(plan.questions(.profileDisagreesWithDevice).count == 1)
        #expect(plan.person("ben").saves.count == 1)
    }

    @Test func aPlayerNamedByAnOnlineProfileSyncsToAHashedCloudFile() throws {
        let snap = twoPeopleOnOneMac()
        let tree = snap.device("mac")
        tree.macSave(usual, marker: "old local", modified: 1_700_000_000)
        tree.macPlist(launcherDomain, ["profiles.online": jsonData(["default": ["mode": "online", "person": "burrow-ada"]])])
        let stem = PlayerProfiles.cloudStem(person: "burrow-ada")
        let named = snap.cloudCopy("c", stem: stem, marker: "named", modified: 1_700_009_000)
        snap.cloudCopy("c", stem: "save", marker: "stale under the old name", modified: 1_700_000_500)
        snap.baseline(hash(snap), beside: tree.mac(usual))
        let plan = try snap.plan()
        let save = try #require(plan.person("ada").saves.first)
        #expect(save.chosen?.fingerprint.hash == named.hash)
        #expect(save.chosen?.cloudFile?.hasSuffix("\(stem).dmsync") == true)
        #expect(plan.questions(.cloudCopiesDiffer).isEmpty)
    }

    private func hash(_ snap: Snap) -> String? { snap.fingerprint(snap.device("mac").mac(usual)).hash }

    @Test func theCloudNameOfAnOnlineProfileIsFNV1aOfThePersonId() {
        #expect(PlayerProfiles.cloudStem(person: "") == "p_cbf29ce484222325")
        #expect(PlayerProfiles.cloudStem(person: "a") == "p_af63dc4c8601ec8c")
    }

    @Test func aHashedCloudFileOfAnotherPersonIsTheirsEvenWithoutTheirDevice() throws {
        let snap = twoPeopleOnOneMac()
        let copy = snap.cloudCopy("c", stem: PlayerProfiles.cloudStem(person: "burrow-ben"), marker: "ben's cloud save")
        let plan = try snap.plan()
        #expect(plan.person("ben").saves.first?.chosen?.fingerprint.hash == copy.hash)
        #expect(plan.person("ada").saves.isEmpty)
    }

    @Test func aHashedCloudFileOfNobodyKnownIsAQuestion() throws {
        let snap = twoPeopleOnOneMac()
        snap.cloudCopy("c", stem: "p_0123456789abcdef", marker: "stranger")
        let plan = try snap.plan()
        #expect(plan.questions(.cloudFileWithoutPlayer).count == 1)
    }
}

@Suite struct MacSaveLocationTests {
    private func libraryMode() -> (Snap, Snap.Tree) {
        let snap = twoPeopleOnOneMac()
        let tree = snap.device("mac")
        tree.write("Volumes/Games/Switch/.nx2apple-library", "")
        tree.writeMac("Application Support/NS Port Builder/library.json", String(decoding: jsonData(["games": [["id": "11111111-2222-3333-4444-555555555555", "titleID": title, "name": "Test Game", "appPath": "/Volumes/Games/Switch/Test Game.app"]], "folders": ["/Volumes/Games/Switch"]]), as: UTF8.self))
        return (snap, tree)
    }

    @Test func theSavePlayedFromIsTheOneTheEngineRecorded() throws {
        let (snap, tree) = libraryMode()
        tree.macSave(usual, marker: "old copy left behind", modified: 1_700_000_000)
        tree.save("Volumes/Games/Switch/save/\(title)", marker: "library copy", modified: 1_700_009_000)
        tree.writeMac("Application Support/nxnative/\(title)/save-location", "/Volumes/Games/Switch/save/\(title)\n")
        let plan = try snap.plan()
        let save = try #require(plan.person("ada").saves.first)
        #expect(save.chosen?.folders == ["devices/mac/root/Volumes/Games/Switch/save/\(title)"])
        #expect(save.gameName == "Test Game")
        #expect(save.alternatives.count == 1)
        #expect(plan.questions(.saveLocationsDiffer).count == 1)
    }

    @Test func aLibraryCopyBeatsTheUsualPlaceWhenNothingIsRecorded() throws {
        let (snap, tree) = libraryMode()
        tree.macSave(usual, marker: "usual")
        tree.save("Volumes/Games/Switch/save/\(title)", marker: "library")
        let save = try #require(try snap.plan().person("ada").saves.first)
        #expect(save.chosen?.folders.first?.contains("Volumes/Games/Switch/save") == true)
    }

    @Test func aCopyInTheUsualPlaceIsUsedWhenTheLibraryHoldsNone() throws {
        let (snap, tree) = libraryMode()
        tree.macSave(usual, marker: "usual only")
        let plan = try snap.plan()
        #expect(plan.person("ada").saves.first?.chosen?.folders.first?.contains("nxnative") == true)
        #expect(plan.questions.isEmpty)
    }

    @Test func aFolderChosenForOneGameWins() throws {
        let snap = twoPeopleOnOneMac()
        let tree = snap.device("mac")
        tree.macSave(usual, marker: "usual")
        tree.save("Volumes/Saves/mine", marker: "chosen")
        tree.macPlist(launcherDomain, ["saves.game.\(title)": jsonData(["saveFolder": "/Volumes/Saves/mine"])])
        let save = try #require(try snap.plan().person("ada").saves.first)
        #expect(save.chosen?.folders == ["devices/mac/root/Volumes/Saves/mine"])
        #expect(save.alternatives.count == 1)
    }

    @Test func aRootChosenForEveryGameIsRead() throws {
        let snap = twoPeopleOnOneMac()
        let tree = snap.device("mac")
        tree.save("Volumes/Saves/\(title)/save", marker: "global root")
        tree.macPlist(launcherDomain, ["saves.global": jsonData(["saveRoot": "/Volumes/Saves", "cloudOn": false])])
        let save = try #require(try snap.plan().person("ada").saves.first)
        #expect(save.chosen?.folders == ["devices/mac/root/Volumes/Saves/\(title)/save"])
    }

    @Test func theDeviceSaveAndSizeRecordsTravelWithTheSlot() throws {
        let snap = twoPeopleOnOneMac()
        let tree = snap.device("mac")
        tree.macSave(usual, marker: "account")
        tree.writeMac(usual + "_device/dev.dat", "device save")
        tree.writeMac(usual + ".size", "1000 10\n")
        tree.writeMac(usual + ".users", "nxnative-users-1 1\n")
        let chosen = try #require(try snap.plan().person("ada").saves.first?.chosen)
        #expect(chosen.folders.count == 2)
        #expect(Set(chosen.siblings.map(\.kind)) == [.deviceSave, .sizeRecord, .usersRegistry])
    }

    @Test func aSetAsideReplacedCopyIsListedAsAKeptVersion() throws {
        let snap = twoPeopleOnOneMac()
        let tree = snap.device("mac")
        tree.macSave(usual, marker: "now")
        tree.macSave(usual + ".replaced-20261201-101010", marker: "before the move")
        let backups = try #require(try snap.plan().person("ada").saves.first).backups
        #expect(backups.map(\.side) == ["replaced"])
    }

    @Test func aPhoneSaveWithPlayersAndCloudNamesIsRead() throws {
        let snap = Snap(people: [Names.ada, Names.ben], devices: [ManifestDevice(id: "tablet", kind: .ipad, owner: "ben")], cloud: [ManifestCloud(id: "c", owner: "ben")])
        let tree = snap.device("tablet")
        tree.save("Documents/games/\(title)/save_user2", marker: "second", modified: 1_700_000_000)
        tree.write("Documents/games/\(title)/save.users", "nxnative-users-2 3\nname 2 Kit\n")
        tree.plist("Library/Preferences/shell-settings.plist", ["players.list": jsonData([["id": "default", "slot": 1, "name": ""], ["id": "kit", "slot": 2, "name": "Kit"]])])
        let plan = try snap.plan()
        #expect(plan.unassigned.saves.count == 1)
        #expect(plan.unassigned.saves.first?.player.nickname == "Kit")
        #expect(plan.questions(.profileNotTiedToPerson).count == 1)
    }
}
