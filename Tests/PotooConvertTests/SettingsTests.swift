import Foundation
import Testing
@testable import PotooConvert

private let title = Names.title
private let launcherDomain = "io.github.lumysia.nx2apple-online"
private let gameDomain = "org.nxnative.\(Names.title.lowercased())"

private func list() -> [String: Any] { ["game": Names.title, "schema": 1, "settings": [
    ["env": "DM_FPS_TARGET", "kind": "choice", "section": "Game", "label": "Frame rate", "note": "", "default": "60", "options": [["30", "30 fps"], ["60", "60 fps"]], "level": "basic"],
    ["env": "DM_RUMBLE", "kind": "toggle", "section": "Controls", "label": "Game rumble", "note": "", "default": "1", "on": "1", "off": "0"],
    ["env": "DM_RUMBLE_GAIN", "kind": "range", "section": "Controls", "label": "Rumble strength", "note": "", "default": "1.0", "min": 0, "max": 16, "step": 0.5, "needs": "DM_RUMBLE=1"],
    ["env": "DM_RENDER_SCALE", "kind": "range", "section": "Game", "label": "Render scale", "note": "", "default": "1.0", "min": 0.5, "max": 1.0, "step": 0.05],
]] }

private let catalogueText = """
name\tclass\tmeaning
DM_FPS_TARGET\tplayer\tframe rate
DM_KEYMAP\tplayer\tkeys
DM_PAD_MAP\tplayer\tbuttons
DM_QOS_MAP\tswitch\texperiment
DM_NVN_GPUPROF\tdiagnostic\tprofiling
DM_AUDIO_CAPTURE\ttest\tonly tests
DM_SAVE_SYNC\tpath\tfolder
"""

private func macSnap(withList: Bool = true, catalogue: Bool = true) -> (Snap, Snap.Tree) {
    let snap = Snap(people: [Names.ada], devices: [Names.mac])
    if withList { snap.launcher("mac").json("\(title).json", list()) }
    if catalogue { snap.catalogue.write("env_switches.tsv", catalogueText) }
    return (snap, snap.device("mac"))
}

private func choices(_ plan: ConversionPlan) -> [SettingChoicePlan] { plan.person("ada").settings.perGame.flatMap(\.choices) }

@Suite struct GameSettingsTests {
    @Test func aChoiceDifferentFromTheBuildDefaultIsKeptWithItsLabelAndDefault() throws {
        let (snap, tree) = macSnap()
        tree.macPlist(gameDomain, ["launcher.DM_FPS_TARGET": "30"])
        let choice = try #require(choices(try snap.plan()).first)
        #expect(choice.key == "DM_FPS_TARGET")
        #expect(choice.value == .string("30"))
        #expect(choice.buildDefault == .string("60"))
        #expect(choice.device == "mac")
        #expect(choice.label == "Frame rate")
        #expect(choice.section == "Game")
    }

    @Test func aChoiceEqualToTheDefaultIsDropped() throws {
        let (snap, tree) = macSnap()
        tree.macPlist(gameDomain, ["launcher.DM_FPS_TARGET": "60", "launcher.DM_RENDER_SCALE": "1"])
        let plan = try snap.plan()
        #expect(choices(plan).isEmpty)
        #expect(plan.person("ada").settings.dropped.map(\.reason) == [.isOldDefault, .isOldDefault])
    }

    @Test func aValueTheGameDoesNotOfferIsDropped() throws {
        let (snap, tree) = macSnap()
        tree.macPlist(gameDomain, ["launcher.DM_FPS_TARGET": "144", "launcher.DM_RENDER_SCALE": "2.5"])
        let dropped = try snap.plan().person("ada").settings.dropped
        #expect(dropped.map(\.reason) == [.valueNotOffered, .valueNotOffered])
    }

    @Test func aSubSettingIsDroppedWhileItsParentIsOff() throws {
        let (snap, tree) = macSnap()
        tree.macPlist(gameDomain, ["launcher.DM_RUMBLE": "0", "launcher.DM_RUMBLE_GAIN": "4"])
        let plan = try snap.plan()
        #expect(choices(plan).map(\.key) == ["DM_RUMBLE"])
        #expect(plan.person("ada").settings.dropped.map(\.reason) == [.parentSettingOff])
    }

    @Test func aSubSettingIsKeptWhileItsParentIsOnByDefault() throws {
        let (snap, tree) = macSnap()
        tree.macPlist(gameDomain, ["launcher.DM_RUMBLE_GAIN": "4"])
        #expect(choices(try snap.plan()).map(\.key) == ["DM_RUMBLE_GAIN"])
    }

    @Test func controlMapsHaveNoRowButTheCatalogueSaysTheyArePlayerSettings() throws {
        let (snap, tree) = macSnap()
        tree.macPlist(gameDomain, ["launcher.DM_PAD_MAP": "A=B,B=A", "launcher.DM_KEYMAP": "W=Up"])
        let plan = try snap.plan()
        #expect(Set(choices(plan).map(\.key)) == ["DM_PAD_MAP", "DM_KEYMAP"])
        #expect(choices(plan).allSatisfy { $0.buildDefault == nil })
    }

    @Test func envTxtLinesAreSortedByTheCatalogueClass() throws {
        let (snap, tree) = macSnap()
        tree.writeMac("Application Support/nxnative/\(title)/env.txt", "# mine\nDM_QOS_MAP=1\nDM_NVN_GPUPROF=1\nDM_AUDIO_CAPTURE=1\nDM_SAVE_SYNC=/somewhere\nDM_UNHEARD_OF=1\nDM_FPS_TARGET=30\nDM_FPS_TARGET=60\n")
        let plan = try snap.plan()
        let reasons = Dictionary(uniqueKeysWithValues: plan.person("ada").settings.dropped.map { ($0.key, $0.reason) })
        #expect(reasons["DM_QOS_MAP"] == .workaround)
        #expect(reasons["DM_NVN_GPUPROF"] == .diagnostic)
        #expect(reasons["DM_AUDIO_CAPTURE"] == .testOnly)
        #expect(reasons["DM_SAVE_SYNC"] == .devicePath)
        #expect(reasons["DM_UNHEARD_OF"] == .notInCatalogue)
        #expect(choices(plan).map(\.key) == ["DM_FPS_TARGET"])
        #expect(choices(plan).first?.value == .string("30"))
        #expect(choices(plan).first?.source.hasSuffix("env.txt") == true)
    }

    @Test func envTxtWinsOverASavedChoice() throws {
        let (snap, tree) = macSnap()
        tree.macPlist(gameDomain, ["launcher.DM_FPS_TARGET": "30"])
        tree.writeMac("Application Support/nxnative/\(title)/env.txt", "DM_FPS_TARGET=60\n")
        #expect(choices(try snap.plan()).isEmpty)
    }

    @Test func withoutTheBuildsListTheDefaultIsUnknownAndItIsAQuestion() throws {
        let (snap, tree) = macSnap(withList: false)
        tree.macPlist(gameDomain, ["launcher.DM_FPS_TARGET": "30"])
        let plan = try snap.plan()
        #expect(choices(plan).first?.buildDefault == nil)
        #expect(plan.questions(.noLauncherList).count == 1)
    }

    @Test func withoutACatalogueTheNoteSaysSo() throws {
        let (snap, tree) = macSnap(catalogue: false)
        tree.macPlist(gameDomain, ["launcher.DM_PAD_MAP": "A=B"])
        let plan = try snap.plan()
        #expect(plan.notes.contains { $0.path == "catalogue" })
        #expect(plan.person("ada").settings.dropped.map(\.reason) == [.notInCatalogue])
    }

    @Test func theLaunchersOwnRowsAreCheckedAgainstTheirOwnDefaults() throws {
        let (snap, tree) = macSnap()
        tree.writeMac("Application Support/NS Port Builder/library.json", String(decoding: jsonData(["games": [["id": "1", "titleID": title, "name": "G", "launchOptions": ["DM_FULLSCREEN": "1", "MAC_GAME_MODE": "0"]]]]), as: UTF8.self))
        let plan = try snap.plan()
        #expect(choices(plan).map(\.key) == ["DM_FULLSCREEN"])
        #expect(choices(plan).first?.source == "library.json launchOptions")
    }

    @Test func aPhoneGamesChoicesComeFromItsSuiteAndItsEnvFile() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.phone])
        snap.launcher("phone").json("\(title).json", list())
        snap.catalogue.write("env_switches.tsv", catalogueText)
        let tree = snap.device("phone")
        tree.plist("Library/Preferences/dev.nx2apple.shell.game.\(title).plist", ["launcher.DM_FPS_TARGET": "30", "padMap": ["A": "B"], "cloudSavesOff": true, "shell.lastPlayed": Date(), "pickedDataBookmark": Data([1])])
        tree.write("Documents/games/\(title)/env.txt", "DM_RUMBLE=0\n")
        let plan = try snap.plan()
        #expect(Set(choices(plan).map(\.key)) == ["DM_FPS_TARGET", "DM_RUMBLE", "padMap"])
        let reasons = Dictionary(uniqueKeysWithValues: plan.person("ada").settings.dropped.map { ($0.key, $0.reason) })
        #expect(reasons["cloudSavesOff"] == .handledElsewhere)
        #expect(reasons["shell.lastPlayed"] == .oldAppState)
        #expect(reasons["pickedDataBookmark"] == .hardwareSpecific)
    }
}

@Suite struct AppWideSettingsTests {
    @Test func aMacChoiceAwayFromTheOldDefaultIsKeptAndTheDefaultIsNot() throws {
        let (snap, tree) = macSnap(withList: false)
        tree.macPlist(launcherDomain, ["returnAfterPlay": false, "consolePrompt": true, "padMerge": true, "appLanguage": "fr", "keyboardPlayerMode": "default"])
        let settings = try snap.plan().person("ada").settings
        #expect(Set(settings.appWide.map(\.key)) == ["returnAfterPlay", "padMerge", "appLanguage"])
        #expect(settings.appWide.first { $0.key == "returnAfterPlay" }?.buildDefault == .bool(true))
        #expect(Set(settings.dropped.filter { $0.reason == .isOldDefault }.map(\.key)) == ["consolePrompt", "keyboardPlayerMode"])
    }

    @Test func buildMachineryStateAndSystemKeysAreDropped() throws {
        let (snap, tree) = macSnap(withList: false)
        tree.macPlist(launcherDomain, ["buildOutputDirectory": "/x", "autoUpdateApp": false, "bcOnCPU": true, "onboarding.completed": true, "gameDisplayUUID": "ABC", "NSWindow Frame Main": "1 2 3 4", "somethingNew": 1, "players.list": Data(), "saves.game.\(title)": Data()])
        let reasons = Dictionary(uniqueKeysWithValues: try snap.plan().person("ada").settings.dropped.map { ($0.key, $0.reason) })
        #expect(reasons["buildOutputDirectory"] == .oldAppMachinery)
        #expect(reasons["autoUpdateApp"] == .oldAppMachinery)
        #expect(reasons["bcOnCPU"] == .workaround)
        #expect(reasons["onboarding.completed"] == .oldAppState)
        #expect(reasons["gameDisplayUUID"] == .hardwareSpecific)
        #expect(reasons["NSWindow Frame Main"] == .oldAppState)
        #expect(reasons["somethingNew"] == .notInCatalogue)
        #expect(reasons["players.list"] == .handledElsewhere)
        #expect(reasons["saves.game.\(title)"] == .handledElsewhere)
    }

    @Test func aJsonControlLayoutIsKeptReadable() throws {
        let (snap, tree) = macSnap(withList: false)
        tree.macPlist(launcherDomain, ["controlLayout": jsonData(["keys": ["jump": 49], "pad": ["A": "B"], "mode": "custom"])])
        let layout = try #require(try snap.plan().person("ada").settings.appWide.first)
        #expect(layout.value.dictionary?["mode"] == .string("custom"))
    }

    @Test func personalDefaultsAreSortedByTheCatalogue() throws {
        let (snap, tree) = macSnap(withList: false)
        snap.catalogue.write("more.tsv", "name\tclass\tmeaning\nDM_LANG\tplayer\tlanguage\nDM_FULLSCREEN\tplayer\tfull\nDM_RUMBLE\tplayer\trumble\n")
        tree.macPlist(launcherDomain, ["personalDefaults": ["DM_LANG": "fr", "DM_FULLSCREEN": "", "DM_RUMBLE": "0"]])
        let settings = try snap.plan().person("ada").settings
        #expect(Set(settings.appWide.map(\.key)) == ["personalDefaults.DM_LANG", "personalDefaults.DM_RUMBLE"])
    }

    @Test func aPhonesShellChoicesAreComparedWithTheirDefaults() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.phone])
        snap.device("phone").plist("Library/Preferences/shell-settings.plist", [
            "touchSize": "large", "touchStick": "corner", "rumbleGain": 1.0, "viewportScale": 0.8, "audioMix": true, "padMap": ["A": "B"],
            "globalDataBookmark": Data([1, 2]), "players.activeSlot": 2, "touchOrientationMigrated": true,
        ])
        let settings = try snap.plan().person("ada").settings
        #expect(Set(settings.appWide.map(\.key)) == ["touchSize", "viewportScale", "audioMix", "padMap"])
        let reasons = Dictionary(uniqueKeysWithValues: settings.dropped.map { ($0.key, $0.reason) })
        #expect(reasons["touchStick"] == .isOldDefault)
        #expect(reasons["rumbleGain"] == .isOldDefault)
        #expect(reasons["globalDataBookmark"] == .hardwareSpecific)
        #expect(reasons["players.activeSlot"] == .handledElsewhere)
    }

    @Test func aSharedEnvFileOnAPhoneIsSortedByTheCatalogue() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.phone])
        snap.catalogue.write("env_switches.tsv", catalogueText)
        snap.device("phone").write("Documents/env.txt", "DM_FPS_TARGET=30\nDM_QOS_MAP=1\n")
        let settings = try snap.plan().person("ada").settings
        #expect(settings.appWide.map(\.key) == ["DM_FPS_TARGET"])
        #expect(settings.dropped.map(\.reason) == [.workaround])
    }

    @Test func settingsOfADeviceNobodyOwnsAreNotPlannedForAnyone() throws {
        let snap = Snap(people: [Names.ada], devices: [ManifestDevice(id: "tablet", kind: .ipad)])
        snap.device("tablet").plist("Library/Preferences/shell-settings.plist", ["touchSize": "large"])
        let plan = try snap.plan()
        #expect(plan.person("ada").settings.appWide.isEmpty)
        #expect(plan.unassigned.settings.appWide.map(\.key) == ["touchSize"])
    }
}
