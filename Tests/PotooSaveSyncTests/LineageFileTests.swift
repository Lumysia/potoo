import Foundation
import PotooInterface
import Testing
@testable import PotooSaveSync

private let mira = SaveOwner.person("person-1")
private let noor = SaveOwner.person("person-2")
private let phone: DeviceRef = "phone"

private func entry(_ id: String, _ digest: String, part: SavePart = .player(.primary)) -> SaveLineageEntry {
    SaveLineageEntry(id: id, title: "0100f00d00010000", part: part, digest: Digest(digest), parents: [], device: "phone", gameBuild: "build", at: Date(timeIntervalSince1970: 1_800_000_000), origin: .played)
}

@Suite struct LineageFileTests {
    @Test func eachOwnersEntriesReadBackAsTheirPartHere() throws {
        let second = SavePart.player(UserSlot(rawValue: 2)!)
        var file = try LineageFile.header()
        file += try LineageFile.line(entry("a", "d1"), owner: mira)
        file += try LineageFile.line(entry("b", "d2"), owner: noor)
        file += try LineageFile.line(entry("c", "d3", part: .device), owner: .device(of: "person-1"))
        #expect(LineageFile.entries(in: file, owner: mira, as: .player(.primary)) == [entry("a", "d1")])
        #expect(LineageFile.entries(in: file, owner: noor, as: second) == [entry("b", "d2", part: second)])
        #expect(LineageFile.entries(in: file, owner: .device(of: "person-1"), as: .device) == [entry("c", "d3", part: .device)])
        #expect(LineageFile.jointEntries(in: file).isEmpty)
    }

    @Test func anEntryWrittenTwiceIsThereOnce() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-lineage-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for made in [entry("a", "d1"), entry("b", "d2"), entry("a", "d1")] { try await HistoryWriter(PlainFiles()).append(made, owner: mira, by: made.device, in: folder) }
        let file = try Data(contentsOf: folder.appendingPathComponent("lineage/phone.lineage"))
        #expect(LineageFile.entries(in: file, owner: mira, as: .player(.primary)).map(\.id) == ["a", "b"])
    }

    @Test func noFileNamesAnyone() throws {
        for owner in [mira, SaveOwner.device(of: "person-1")] {
            let line = String(decoding: try LineageFile.line(entry("a", "d1"), owner: owner), as: UTF8.self)
            #expect(!line.contains("person-1"))
        }
        #expect(LineageFile.name(of: mira).wholeMatch(of: /p_[0-9a-f]{16}/) != nil)
    }

    @Test func twoPeoplesDeviceSavesStayApart() throws {
        let owner = SaveOwner.device(of: "person-1"), other = SaveOwner.device(of: "person-2")
        var file = try LineageFile.header()
        let old = String(decoding: try Wire.encode(entry("a", "d1", part: .device)), as: UTF8.self)
        file += Data("{\"owner\":\"device\",\"entry\":\(old)}\n".utf8)
        file += try LineageFile.line(entry("b", "d2", part: .device), owner: owner)
        #expect(LineageFile.entries(in: file, owner: owner, as: .device).map(\.id) == ["b"])
        #expect(LineageFile.entries(in: file, owner: other, as: .device).isEmpty)
        #expect(LineageFile.unownedDeviceEntries(in: file).map(\.id) == ["a"])
    }

    @Test func aFileFromBeforeSavesWereSeparateReadsAsItWas() {
        let file = Data("""
        {"format":"potoo.save-lineage","version":1}
        {"at":1800000000000,"device":"phone","digest":"d1","gameBuild":"build","id":"a","origin":"played","parents":[],"slot":1,"title":"0100f00d00010000"}

        """.utf8)
        #expect(LineageFile.jointEntries(in: file) == [entry("a", "d1")])
        #expect(LineageFile.entries(in: file, owner: mira, as: .player(.primary)).isEmpty)
    }

    @Test func aLineCutShortIsSkipped() throws {
        var file = try LineageFile.header()
        file += try LineageFile.line(entry("a", "d1"), owner: mira)
        file += try LineageFile.line(entry("b", "d2"), owner: mira).prefix(20)
        #expect(LineageFile.entries(in: file, owner: mira, as: .player(.primary)).map(\.id) == ["a"])
        #expect(!LineageFile.isWhole(file))
    }

    @Test func aLineCutShortMakesWayForTheNextEntry() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).lineage")
        defer { try? FileManager.default.removeItem(at: file) }
        try LineageFile.append([entry("a", "d1")], owner: mira, to: file)
        let whole = try Data(contentsOf: file)
        try (whole + LineageFile.line(entry("b", "d2"), owner: mira).prefix(20)).write(to: file)
        for _ in 1...2 { try LineageFile.append([entry("b", "d2")], owner: mira, to: file) }
        try LineageFile.append([entry("c", "d3")], owner: mira, to: file)
        let repaired = try Data(contentsOf: file)
        #expect(LineageFile.entries(in: repaired, owner: mira, as: .player(.primary)).map(\.id) == ["a", "b", "c"])
        #expect(LineageFile.isWhole(repaired))
    }

    @Test func aDamagedLineIsNeverTakenForTheOneAfterIt() throws {
        let a = try LineageFile.line(entry("a", "d1"), owner: mira), b = try LineageFile.line(entry("b", "d2"), owner: mira), header = try LineageFile.header(), end = Data("\n".utf8)
        for length in [1, 20, b.count - 8] { #expect(!LineageFile.isWhole(header + a.prefix(length) + end + b)) }
        #expect(!LineageFile.isWhole(header + a + b.prefix(20) + end + b))
        #expect(!LineageFile.isWhole(header + a + b.dropLast(8) + end))
    }

    @Test func aMendedFileKeepsWhatCanBeRead() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-lineage-\(UUID().uuidString)", isDirectory: true), file = folder.appendingPathComponent("lineage/phone.lineage")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let history = HistoryWriter(PlainFiles()), header = try LineageFile.header(), end = Data("\n".utf8)
        let a = try LineageFile.line(entry("a", "d1"), owner: mira), b = try LineageFile.line(entry("b", "d2"), owner: noor), c = try LineageFile.line(entry("c", "d3"), owner: mira)
        try await history.append(entry("a", "d1"), owner: mira, by: phone, in: folder)
        for damaged in [header + a + b.dropLast(8) + end + c, Data("{".utf8) + end + a + c, a + c.dropLast()] {
            try damaged.write(to: file)
            #expect(!LineageFile.isWhole(damaged))
            try await history.mend(in: folder, by: "phone")
            let mended = try Data(contentsOf: file)
            #expect(mended == header + a + c)
        }
        let newer = Data(#"{"format":"potoo.save-lineage","version":3}"#.utf8) + end + b.dropLast(8)
        try newer.write(to: file)
        try await history.mend(in: folder, by: "phone")
        await #expect(throws: Reason.needsNewerApp) { try await history.append(entry("c", "d3"), owner: mira, by: phone, in: folder) }
        #expect(try Data(contentsOf: file) == newer)
    }

    @Test func aNewerFormatIsSkippedWhole() throws {
        var file = Data(#"{"format":"potoo.save-lineage","version":99}"#.utf8) + Data("\n".utf8)
        file += try LineageFile.line(entry("a", "d1"), owner: mira)
        #expect(LineageFile.entries(in: file, owner: mira, as: .player(.primary)).isEmpty)
        #expect(LineageFile.entries(in: Data("not a lineage file\n".utf8), owner: mira, as: .player(.primary)).isEmpty)
    }

    @Test func anEntryThatOnlyLacksItsLineEndStays() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).lineage")
        defer { try? FileManager.default.removeItem(at: file) }
        try (LineageFile.header() + LineageFile.line(entry("a", "d1"), owner: mira) + LineageFile.line(entry("b", "d2"), owner: mira).dropLast()).write(to: file)
        try LineageFile.append([entry("c", "d3")], owner: mira, to: file)
        let written = try Data(contentsOf: file)
        #expect(LineageFile.entries(in: written, owner: mira, as: .player(.primary)).map(\.id) == ["a", "b", "c"])
        #expect(LineageFile.isWhole(written))
    }

    @Test func onlyAFileThisPotooReadsToTheEndIsWhole() throws {
        let header = try LineageFile.header(), line = try LineageFile.line(entry("a", "d1"), owner: mira), joint = try Wire.encode(entry("a", "d1"))
        #expect(LineageFile.isWhole(header + line))
        #expect(LineageFile.isWhole(header))
        #expect(LineageFile.isWhole(Data(#"{"format":"potoo.save-lineage","version":1}"#.utf8) + Data("\n".utf8) + joint))
        #expect(!LineageFile.isWhole(header + Data("{}\n".utf8) + line))
        for version in [0, 3, 99] {
            let other = Data(#"{"format":"potoo.save-lineage","version":\#(version)}"#.utf8) + Data("\n".utf8)
            #expect(!LineageFile.isWhole(other + line))
        }
        #expect(!LineageFile.isWhole(Data()))
    }
}
