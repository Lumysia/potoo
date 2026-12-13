import Foundation
import Testing
@testable import PotooConvert

private let title = Names.title
private let usual = "Application Support/nxnative/\(title)/save"
private let cheats = "Application Support/nxnative/\(title)/cheats"

private func verdict(_ prepare: (Snap, Snap.Tree) -> Void, phone: Bool = false) throws -> CleanVerdict {
    let snap = Snap(people: [Names.ada], devices: phone ? [Names.mac, Names.phone] : [Names.mac])
    let tree = snap.device("mac")
    tree.macSave(usual, marker: "save")
    prepare(snap, tree)
    return try #require(try snap.plan().person("ada").saves.first).clean
}

@Suite struct CleanVerdictTests {
    @Test func aGameWithNoCheatsOrModsIsClean() throws {
        #expect(try verdict { _, _ in } == .clean)
    }

    @Test func cheatsSwitchedOnMakeTheSaveNotClean() throws {
        let result = try verdict { _, tree in
            tree.writeMac("\(cheats)/ABCD.txt", "[Max]\n04000000 0 0\n")
            tree.writeMac("\(cheats)/ABCD.enabled", "Max\n")
        }
        #expect(result.status == .notClean)
        #expect(result.reasons.first?.contains("ABCD: Max") == true)
    }

    @Test func cheatFilesWithNothingSwitchedOnCannotBeTold() throws {
        let result = try verdict { _, tree in tree.writeMac("\(cheats)/ABCD.txt", "[Max]\n") }
        #expect(result.status == .cannotTell)
    }

    @Test func aMasterSwitchOffDoesNotErasePastUseButTheOldFilesDoNotSayEither() throws {
        let result = try verdict { _, tree in
            tree.writeMac("\(cheats)/ABCD.enabled", "Max\n")
            tree.writeMac("\(cheats)/.cheats-off-\(title)", "")
        }
        #expect(result.status == .cannotTell)
    }

    @Test func aCheatRunReceiptShowsTheyRan() throws {
        let result = try verdict { _, tree in tree.writeMac("\(cheats)/.cheats-stable.json", "{}") }
        #expect(result.status == .notClean)
        #expect(result.reasons.joined().contains(".cheats-stable.json"))
    }

    @Test func modsSwitchedOnCannotBeTold() throws {
        let result = try verdict { _, tree in
            tree.writeMac("Application Support/NS Port Builder/library.json", String(decoding: jsonData(["games": [["id": "1", "titleID": title, "name": "G", "mods": ["Hard Mode"]]]]), as: UTF8.self))
        }
        #expect(result.status == .cannotTell)
        #expect(result.reasons.joined().contains("Hard Mode"))
    }

    @Test func cheatsOnAnotherDeviceOfThePersonCount() throws {
        let result = try verdict({ snap, _ in
            snap.device("phone").write("Documents/games/\(title)/cheats/FEED.enabled", "Infinite\n")
        }, phone: true)
        #expect(result.status == .notClean)
        #expect(result.reasons.first?.hasPrefix("phone:") == true)
    }

    @Test func aPhoneModFolderCannotBeTold() throws {
        let result = try verdict({ snap, _ in
            snap.device("phone").write("Documents/games/\(title)/mods/Retexture/romfs/a.bin", "x")
            snap.device("phone").write("Documents/games/\(title)/mods/.hidden/romfs/a.bin", "x")
        }, phone: true)
        #expect(result.status == .cannotTell)
        #expect(result.reasons.joined().contains("Retexture"))
        #expect(!result.reasons.joined().contains(".hidden"))
    }

    @Test func cheatsBeatModsInTheStatusAndBothAreListed() throws {
        let result = try verdict { _, tree in
            tree.writeMac("\(cheats)/ABCD.enabled", "Max\n")
            tree.writeMac("Application Support/NS Port Builder/library.json", String(decoding: jsonData(["games": [["id": "1", "titleID": title, "name": "G", "mods": ["Hard Mode"]]]]), as: UTF8.self))
        }
        #expect(result.status == .notClean)
        #expect(result.reasons.count == 2)
    }
}
