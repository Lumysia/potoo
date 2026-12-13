import Foundation
import Testing
@testable import PotooConvert

private let title = Names.title
private let usual = "Application Support/nxnative/\(title)/save"
private let launcherDomain = "io.github.lumysia.nx2apple-online"

@Suite struct CloudPlaceholderTests {
    @Test func aNamedCloudFileNotDownloadedIsAskedAboutAndTheOldNameDoesNotStandIn() throws {
        let snap = Snap(people: [Names.ada, Names.ben], devices: [Names.mac], cloud: [ManifestCloud(id: "c", owner: "ada")])
        let tree = snap.device("mac")
        tree.macSave(usual, marker: "the player's own save", modified: 1_700_000_000)
        tree.macPlist(launcherDomain, ["profiles.online": jsonData(["default": ["mode": "online", "person": "burrow-ada"]])])
        let stem = PlayerProfiles.cloudStem(person: "burrow-ada")
        snap.cloud("c").write("\(title)/.\(stem).dmsync.icloud", "")
        let legacy = snap.cloudCopy("c", stem: "save", marker: "older copy under the old name", modified: 1_699_000_000)
        snap.baseline(snap.fingerprint(tree.mac(usual)).hash, beside: tree.mac(usual))

        let plan = try snap.plan()
        let save = try #require(plan.person("ada").saves.first)
        #expect(save.chosen?.origin == .device)
        #expect(save.chosen?.fingerprint.hash != legacy.hash)
        let asked = plan.questions(.cloudUnreadable)
        #expect(asked.count == 1)
        #expect(asked.first?.details.contains { $0.contains(stem) && $0.contains("not downloaded") } == true)
    }

    @Test func aCloudOnlyPlaceholderIsAPendingDownloadNotNothing() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac], cloud: [ManifestCloud(id: "c", owner: "ada")])
        snap.cloud("c").write("\(title)/.save.dmsync.icloud", "")

        let plan = try snap.plan()
        let asked = plan.questions(.cloudUnreadable)
        #expect(asked.count == 1)
        #expect(asked.first?.person == "ada")
        #expect(asked.first?.details.contains { $0.contains("not downloaded") } == true)
    }
}
