import Foundation
import PotooInterface
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

struct SaveFinderTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("save-finder-\(UUID().uuidString)", isDirectory: true)

    private func write(_ text: String, _ path: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func find(_ path: String, of title: TitleID? = nil) throws -> [FoundSave] {
        let finder = SaveFinder(staging: root.appendingPathComponent("staging"), hash: { save throws(Reason) in
            let parent = save.deletingLastPathComponent()
            let files = FileManager.default.enumerator(atPath: parent.path)?.compactMap { $0 as? String }.sorted() ?? []
            return files.isEmpty ? nil : files.joined(separator: ",")
        })
        return try finder.find(in: root.appendingPathComponent(path), of: title)
    }

    private func staged(_ save: FoundSave, _ path: String) -> String? {
        try? String(contentsOf: save.folder.appendingPathComponent(path), encoding: .utf8)
    }

    @Test func anOlderAppsGameFolderGivesASavePerPlayerAndTheDevices() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("meadow", "Field Trip [0100AAAA0000B000]/save/main")
        try write("shared", "Field Trip [0100AAAA0000B000]/save_device/system")
        try write("4096 1024\n", "Field Trip [0100AAAA0000B000]/save.size")
        try write("river", "Field Trip [0100AAAA0000B000]/save_user2/main")
        try write("nxnative-users-2 03\nname 1 Mika\nname 2 Ren\n", "Field Trip [0100AAAA0000B000]/save.users")
        try write("stale", "Field Trip [0100AAAA0000B000]/save-backups/old/main")

        let found = try find("Field Trip [0100AAAA0000B000]")

        #expect(found.map(\.player) == ["Mika", "Ren", nil])
        #expect(found.map(\.kind) == [.player, .player, .device])
        #expect(found.allSatisfy { $0.title == "0100AAAA0000B000" && $0.source == .nxnative })
        #expect(staged(found[0], "save/main") == "meadow")
        #expect(staged(found[0], "save.size") == "4096 1024\n")
        #expect(staged(found[1], "save/main") == "river")
        #expect(staged(found[2], "save/system") == "shared")
        #expect(staged(found[2], "save.size") == nil)
        #expect(found[0].digest != found[1].digest)
    }

    @Test func aSwitch2GamesFolderNamesItsSave() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("lantern", "Old Build/save/0400AAAA0000B000/main")
        #expect(try find("Old Build").map(\.title) == ["0400AAAA0000B000"])
    }

    @Test func theConsoleUserOfAnOlderAppGoesWithItsFirstPlayersSaves() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("00112233445566AA\n", "Backup/device-uid")
        try write("island", "Backup/games/0100AAAA0000B000/save/main")
        try write("guest", "Backup/games/0100AAAA0000B000/save_user2/main")
        try write("00112233445566bb", "Two/first/device-uid")
        try write("00112233445566cc", "Two/second/device-uid")
        try write("island", "Two/second/0100AAAA0000B000/save/main")

        #expect(try find("Backup").map(\.consoleUser) == ["00112233445566AA", nil])
        #expect(try find("Two").map(\.consoleUser) == [nil])
    }

    @Test func aLibraryFolderNamesEachGameByItsFolder() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("lap 3", "Games/save/0100AAAA0000C000/progress")
        try write("lap 9", "Games/save/0100AAAA0000D000/progress")

        let found = try find("Games")

        #expect(found.map(\.title) == ["0100AAAA0000C000", "0100AAAA0000D000"])
        #expect(staged(found[1], "save/progress") == "lap 9")
    }

    @Test func aRyujinxFolderGivesTheCommittedCopyOfEachUsersSave() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let user = "00112233445566778899aabbccddeeff"
        try write(#"{"profiles":[{"user_id":"\#(user)","name":"Ren"}],"last_opened":"\#(user)"}"#, "Ryujinx/system/Profiles.json")
        try writeExtraData(program: 0x0100AAAA0000E000, user: user, type: 1, data: 0x80000, journal: 0x40000, "Ryujinx/bis/user/save/0000000000000001/ExtraData0")
        try write("committed", "Ryujinx/bis/user/save/0000000000000001/0/main")
        try write("half written", "Ryujinx/bis/user/save/0000000000000001/1/main")
        try writeExtraData(program: 0x0100AAAA0000E000, user: String(repeating: "0", count: 32), type: 3, data: 0x10000, journal: 0x10000, "Ryujinx/bis/user/save/0000000000000002/ExtraData0")
        try write("console", "Ryujinx/bis/user/save/0000000000000002/0/system")
        try writeExtraData(program: 0x0100AAAA0000E000, user: user, type: 2, data: 0x10000, journal: 0, "Ryujinx/bis/user/save/0000000000000003/ExtraData0")
        try write("news", "Ryujinx/bis/user/save/0000000000000003/0/feed")

        let found = try find("Ryujinx")

        #expect(found.map(\.kind) == [.player, .device])
        #expect(found.allSatisfy { $0.title == "0100AAAA0000E000" })
        #expect(found.first?.player == "Ren")
        #expect(found.first?.source == .ryujinx)
        #expect(staged(try #require(found.first), "save/main") == "committed")
        #expect(staged(try #require(found.last), "save/system") == "console")
        #expect(staged(try #require(found.last), "save.size") == "65536 65536\n")
        #expect(staged(try #require(found.first), "save.size") == "524288 262144\n")
    }

    @Test func bareFilesTakeTheGameFromTheFolderNameOrFromTheCaller() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("chapter 2", "0x0100AAAA0000F000 Lantern Road/main")
        try write("chapter 5", "Lantern Road backup/main")

        #expect(try find("0x0100AAAA0000F000 Lantern Road").map(\.title) == ["0100AAAA0000F000"])
        let unnamed = try find("Lantern Road backup")
        #expect(unnamed.map(\.title) == [nil])
        #expect(unnamed.map(\.source) == [.files])
        #expect(try find("Lantern Road backup", of: "0100AAAA0000F000").map(\.title) == ["0100AAAA0000F000"])
    }

    @Test func anotherPlatformsTitleIsNotReadAsASwitchGames() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["KITE-0100AAAA0000F000", "Old [K1-0100AAAA0000F000]", "backup-0100AAAA0000F000"] { try write("chapter 2", "\(name)/main") }

        #expect(try find("KITE-0100AAAA0000F000").map(\.title) == [nil])
        #expect(try find("Old [K1-0100AAAA0000F000]").map(\.title) == [nil])
        #expect(try find("backup-0100AAAA0000F000").map(\.title) == ["0100AAAA0000F000"])
    }

    @Test(arguments: [[SaveKind.player], [.device], [.player, .device]])
    func exportedSavesComeBackAsTheyWere(_ kinds: [SaveKind]) throws {
        var folders: [SaveKind: URL] = [:]
        for kind in kinds {
            try write("a harvest", "kept/\(kind.rawValue)/save/slot/main.dat")
            try write("4194304 1048576\n", "kept/\(kind.rawValue)/save.size")
            folders[kind] = root.appendingPathComponent("kept/\(kind.rawValue)", isDirectory: true)
        }
        for (game, title, user) in [("Lantern Valley", "0100000000010000", "1122334455667788"), ("Harbor", "0100000000020000", "8877665544332211")] {
            let copies = SaveCopies(title: TitleID(title), folders: folders, player: "Robin", consoleUser: user)
            try SaveLayout.write(copies, device: "0000000000000001", in: root.appendingPathComponent("out/\(game)", isDirectory: true))
        }

        let found = try find("out")

        #expect(found.count == kinds.count * 2)
        for (title, user) in [("0100000000010000", "1122334455667788"), ("0100000000020000", "8877665544332211")] {
            let game = found.filter { $0.title == TitleID(title) }
            #expect(Set(game.map(\.kind)) == Set(kinds))
            #expect(game.allSatisfy { $0.consoleUser == user })
            #expect(game.filter { $0.kind == .player }.allSatisfy { $0.player == "Robin" })
            #expect(game.allSatisfy { staged($0, "save/slot/main.dat") == "a harvest" })
        }
    }

    @Test func anEmptyFolderHoldsNoSave() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("empty/save"), withIntermediateDirectories: true)

        #expect(try find("empty").isEmpty)
    }

    private func writeExtraData(program: UInt64, user: String, type: UInt8, data: UInt64, journal: UInt64, _ path: String) throws {
        var bytes = [UInt8](repeating: 0, count: 0x200)
        func put(_ value: UInt64, at offset: Int) {
            for index in 0..<8 { bytes[offset + index] = UInt8(truncatingIfNeeded: value >> (8 * UInt64(index))) }
        }
        put(program, at: 0)
        put(UInt64(user.prefix(16), radix: 16) ?? 0, at: 0x08)
        put(UInt64(user.suffix(16), radix: 16) ?? 0, at: 0x10)
        bytes[0x20] = type
        put(data, at: 0x58)
        put(journal, at: 0x60)
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: file)
    }
}
