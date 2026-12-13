import Foundation
import PotooInterface
import Testing

struct SaveLineageTests {
    func entry(_ id: String, _ digest: String, _ parents: [String], origin: SaveOrigin = .played, clean: Bool = true) -> SaveLineageEntry {
        SaveLineageEntry(id: id, title: "0100aaaa00010000", slot: .primary, digest: Digest(digest), parents: parents, device: "d", gameBuild: "b1", at: Date(timeIntervalSince1970: Double(id.hashValue & 0xffff)), origin: origin, clean: clean)
    }

    @Test func restoringOldContentKeepsOneHead() {
        let lineage = SaveLineage([entry("1", "s0", []), entry("2", "x", ["1"]), entry("3", "y", ["2"]), entry("4", "x", ["3"], origin: .restored)])
        #expect(lineage.heads.map(\.id) == ["4"])
        #expect(lineage.isOnPath("y", to: lineage.heads[0]))
    }

    @Test func forksNeedAChoiceAndAChoiceDoesNotInheritTheOtherSide() {
        let fork = [entry("1", "a0", []), entry("2", "a1", ["1"]), entry("3", "b1", ["1"], clean: false)]
        #expect(SaveLineage(fork).heads.count == 2)
        let clean = SaveLineage(fork + [entry("4", "a1", ["2", "3"], origin: .chosen)])
        #expect(clean.heads.map(\.id) == ["4"])
        #expect(clean.isOnPath("b1", to: clean.heads[0]))
        #expect(clean.isClean(clean.heads[0]))
        let unclean = SaveLineage(fork + [entry("4", "b1", ["2", "3"], origin: .chosen)])
        #expect(!unclean.isClean(unclean.heads[0]))
    }

    @Test func importsMakeEveryLaterVersionUnclean() {
        let lineage = SaveLineage([entry("1", "i", [], origin: .imported), entry("2", "p", ["1"])])
        #expect(!lineage.isClean(lineage.heads[0]))
    }

    @Test func thePlayButtonDecidesInOnePlace() {
        let title: TitleID = "0100aaaa00010000"
        #expect(PlayAction.decide(title, launch: .unavailable(.notInstalled), capabilities: [.onlineRooms], onlineIdentity: "p") == .unavailable(.notInstalled))
        #expect(PlayAction.decide(title, launch: .available, capabilities: [.cloudSaves], onlineIdentity: "p") == .start(LaunchRequest(title: title)))
        #expect(PlayAction.decide(title, launch: .available, capabilities: [.localWireless], onlineIdentity: nil) == .choose(PlayOptions(offline: LaunchRequest(title: title, offline: true), together: .unavailable(.noOnlineIdentity))))
    }
}
