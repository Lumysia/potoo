import Foundation
import PotooInterface
import Testing

struct SaveLineageTests {
    func entry(_ id: String, _ digest: String, _ parents: [String], origin: SaveOrigin = .played, source: String? = nil) -> SaveLineageEntry {
        SaveLineageEntry(id: id, title: "0100aaaa00010000", part: .player(.primary), digest: Digest(digest), parents: parents, device: "d", gameBuild: "b1", at: Date(timeIntervalSince1970: Double(id.hashValue & 0xffff)), origin: origin, source: source)
    }

    @Test func restoringOldContentKeepsOneHead() {
        let lineage = SaveLineage([entry("1", "s0", []), entry("2", "x", ["1"]), entry("3", "y", ["2"]), entry("4", "x", ["3"], origin: .restored)])
        #expect(lineage.heads.map(\.id) == ["4"])
        #expect(lineage.isOnPath("y", to: lineage.heads[0]))
    }

    @Test func aChoiceSettlesAFork() {
        let fork = [entry("1", "a0", []), entry("2", "a1", ["1"]), entry("3", "b1", ["1"])]
        #expect(SaveLineage(fork).heads.count == 2)
        #expect(SaveLineage(fork).forked)
        let chosen = SaveLineage(fork + [entry("4", "a1", ["2", "3"], origin: .chosen, source: "2")])
        #expect(chosen.heads.map(\.id) == ["4"])
        #expect(!chosen.forked)
        #expect(chosen.isOnPath("b1", to: chosen.heads[0]))
        #expect(!SaveLineage([entry("1", "s", []), entry("2", "a", ["1"]), entry("3", "a", ["1"])]).forked, "heads with the same bytes are one line")
    }

    @Test func contentTakenBeforeItsHistoryArrivedLinksUpWhenItDoes() {
        let taken = [entry("x", "k", [], origin: .chosen), entry("c", "c1", ["x"])]
        #expect(SaveLineage(taken).heads.map(\.id) == ["c"])
        let lineage = SaveLineage(taken + [entry("k", "k", [], origin: .converted)])
        #expect(lineage.heads.map(\.id) == ["c"])
        #expect(lineage.isOnPath("k", to: lineage.heads[0]))
        #expect(lineage.source(of: taken[0])?.id == "k")
        let twoTakers = SaveLineage([entry("x", "k", [], origin: .chosen), entry("y", "k", [], origin: .chosen)])
        #expect(twoTakers.source(of: twoTakers.entries[0]) == nil, "two takings of the same unknown bytes don't vouch for each other")
    }

    @Test func contentTakenWithoutItsHistoryNeverSettlesALaterRestoreOfIt() {
        let entries = [
            entry("p1", "h1", []), entry("p2", "h2", ["p1"]), entry("p3", "h1", ["p2"], origin: .restored, source: "p1"),
            entry("m0", "h1", [], origin: .chosen), entry("m1", "m2", ["m0"]),
        ]
        let lineage = SaveLineage(entries)
        #expect(lineage.source(of: entries[3])?.id == "p1")
        #expect(lineage.heads.map(\.id) == ["m1", "p3"])
        let unnamed = SaveLineage([entry("p1", "h1", []), entry("p2", "h2", ["p1"]), entry("p3", "h1", ["p2"], origin: .restored)])
        #expect(unnamed.heads.map(\.id) == ["p3"])
        var early = entries[0]
        early.at = .distantFuture
        #expect(SaveLineage([early] + entries.dropFirst()).source(of: entries[3])?.id == "p1")
    }

    @Test func entriesThatEachTookWhatTheOtherMadeStillHaveAHead() {
        let entries = [entry("a", "x", [], origin: .chosen), entry("b", "y", ["a"]), entry("c", "y", [], origin: .chosen), entry("d", "x", ["c"])]
        for order in [entries, entries.reversed(), [entries[2], entries[0], entries[3], entries[1]]] {
            let lineage = SaveLineage(order)
            #expect(!lineage.heads.isEmpty)
            #expect(lineage.heads == SaveLineage(entries).heads)
        }
    }

    @Test func thePlayButtonDecidesInOnePlace() {
        let title: TitleID = "0100aaaa00010000"
        #expect(PlayAction.decide(title, launch: .unavailable(.notInstalled), capabilities: [.onlineRooms], onlineIdentity: "p") == .unavailable(.notInstalled))
        #expect(PlayAction.decide(title, launch: .available, capabilities: [.cloudSaves], onlineIdentity: "p") == .start(LaunchRequest(title: title)))
        #expect(PlayAction.decide(title, launch: .available, capabilities: [.localWireless], onlineIdentity: nil) == .choose(PlayOptions(offline: LaunchRequest(title: title, offline: true), together: .unavailable(.noOnlineIdentity))))
        #expect(PlayAction.decide(title, launch: .available, capabilities: [.localWireless], modWantsLAN: true, onlineIdentity: nil) == .choose(PlayOptions(localNetwork: LaunchRequest(title: title), offline: LaunchRequest(title: title, offline: true), together: .unavailable(.noOnlineIdentity))))
    }
}
