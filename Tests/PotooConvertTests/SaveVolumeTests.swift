import Foundation
import Testing
@testable import PotooConvert

private let title = Names.title

@Suite struct SaveVolumeTests {
    @Test func aSaveFolderOnAVolumeMissingFromTheSnapshotIsSaidFirst() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac])
        let tree = snap.device("mac")
        tree.macSave("Application Support/nxnative/\(title)/save", marker: "older home copy")
        tree.writeMac("Application Support/nxnative/\(title)/save-location", "/Volumes/Game Drive/save/\(title)\n")

        let plan = try snap.plan()
        let asked = plan.questions(.saveVolumeMissing)
        #expect(asked.count == 1)
        #expect(plan.questions.first?.kind == .saveVolumeMissing)
        #expect(asked.first?.device == "mac")
        #expect(asked.first?.summary.contains("/Volumes/Game Drive") == true)
        #expect(asked.first?.details.contains { $0.contains(title) } == true)
        let summary = PlanSummary.render(plan).split(separator: "\n").map(String.init)
        #expect(summary.dropFirst().first { !$0.isEmpty }?.hasPrefix("Incomplete") == true)
    }

    @Test func aMountedVolumeInTheSnapshotIsNotAsked() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac])
        let tree = snap.device("mac")
        tree.save("Volumes/Game Drive/save/\(title)", marker: "drive copy")
        tree.writeMac("Application Support/nxnative/\(title)/save-location", "/Volumes/Game Drive/save/\(title)\n")

        let plan = try snap.plan()
        #expect(plan.questions(.saveVolumeMissing).isEmpty)
        #expect(plan.person("ada").saves.first?.chosen?.folders.first?.contains("Volumes/Game Drive") == true)
    }

    @Test func onlyPathsUnderVolumesNameOne() {
        #expect(SaveVolumes.volume(of: "/Volumes/Game Drive/save/x") == "/Volumes/Game Drive")
        #expect(SaveVolumes.volume(of: "/Users/ada/Volumes/x") == nil)
        #expect(SaveVolumes.volume(of: "/Volumes") == nil)
    }

    @Test func theLiveCheckNamesEveryGameWhoseRecordedFolderIsOnAnUnmountedVolume() {
        let snap = Snap(people: [Names.ada], devices: [Names.mac])
        let home = snap.scratch.url("home")
        let games = "home/Library/Application Support/nxnative"
        _ = snap.scratch.write("\(games)/\(title)/save-location", "/Volumes/Game Drive/save/\(title)\n")
        _ = snap.scratch.write("\(games)/\(Names.other)/save-location", "/Volumes/Other/save/\(Names.other)\n")
        _ = snap.scratch.write("\(games)/0100000000001000/save-location", "/Users/ada/saves\n")

        let found = MountedVolumes.unmountedSaveFolders(home: home) { $0 == "/Volumes/Other" }
        #expect(found == [UnmountedSaveFolder(title: title, folder: "/Volumes/Game Drive/save/\(title)", volume: "/Volumes/Game Drive")])
    }
}
