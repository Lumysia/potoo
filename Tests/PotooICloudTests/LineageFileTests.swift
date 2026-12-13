import Foundation
import PotooInterface
import Testing
@testable import PotooICloud

private func entry(_ id: String, _ digest: String, slot: UserSlot = .primary) -> SaveLineageEntry {
    SaveLineageEntry(id: id, title: "0100f00d00010000", slot: slot, digest: Digest(digest), parents: [], device: "phone", gameBuild: "build", at: Date(timeIntervalSince1970: 1_800_000_000), origin: .played, clean: true)
}

@Suite struct LineageFileTests {
    @Test func appendedEntriesReadBack() throws {
        var file = try LineageFile.header()
        file += try LineageFile.line(entry("a", "d1"))
        file += try LineageFile.line(entry("b", "d2", slot: UserSlot(rawValue: 2)!))
        #expect(LineageFile.entries(in: file) == [entry("a", "d1"), entry("b", "d2", slot: UserSlot(rawValue: 2)!)])
    }

    @Test func aLineCutShortIsSkipped() throws {
        var file = try LineageFile.header()
        file += try LineageFile.line(entry("a", "d1"))
        file += try LineageFile.line(entry("b", "d2")).prefix(20)
        #expect(LineageFile.entries(in: file).map(\.id) == ["a"])
    }

    @Test func aNewerFormatIsSkippedWhole() throws {
        var file = Data(#"{"format":"potoo.save-lineage","version":99}"#.utf8) + Data("\n".utf8)
        file += try LineageFile.line(entry("a", "d1"))
        #expect(LineageFile.entries(in: file).isEmpty)
        #expect(LineageFile.entries(in: Data("not a lineage file\n".utf8)).isEmpty)
    }
}
