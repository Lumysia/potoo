import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooPSP

struct PSPCheatTests {
    private static let title: TitleID = "PSP-ULUS10041", build: GameBuildID = "ULUS10041-1.00"

    @Test func whatAPlayerWritesIsAFileTheEngineReads() async throws {
        let files = FakeSharedFiles(), cheats = PSPCheats(files: files)
        let file = files.root.appending(path: "Cheats/PSP-ULUS10041/ULUS10041.ini")
        try await cheats.save(CheatDraft(name: "Big Wallet", code: "20123456 270F\n"), replacing: nil, of: Self.title, build: Self.build)
        try await cheats.turn("Big Wallet", on: true, of: Self.title, build: Self.build)
        #expect(try String(contentsOf: file, encoding: .utf8) == "_S ULUS-10041\n_C1 Big Wallet\n_L 0x20123456 0x0000270F\n")
        try await cheats.save(CheatDraft(name: "Bigger Wallet", code: "_L 0x20123456 0x0001869F"), replacing: "Big Wallet", of: Self.title, build: Self.build)
        let list = try await cheats.cheats(of: Self.title, build: Self.build)
        #expect(list.cheats == [Cheat(id: "Bigger Wallet", name: "Bigger Wallet", isOn: true, isOwn: true, code: "_L 0x20123456 0x0001869F")])
        #expect(!list.hasCollections)
        #expect(try await cheats.overlays(for: Self.title, build: Self.build).map(\.location.lastPathComponent) == ["PSP-ULUS10041"])
        try await cheats.remove("Bigger Wallet", of: Self.title, build: Self.build)
        #expect(try await cheats.cheats(of: Self.title, build: Self.build).cheats.isEmpty)
    }

    @Test func aPieceOfACheatFileBringsItsCheats() throws {
        let pasted = "_S ULUS-10041\n_G Lantern\n_C1 Wallet\n_L 0x20123456 0x1\n_C0 Lives\n_M 0x02000000 0x63"
        let entries = try PSPCheatFile.entries(name: "Pasted", code: pasted)
        #expect(entries == [.init(name: "Wallet", lines: ["_L 0x20123456 0x00000001"]), .init(name: "Lives", lines: ["_M 0x02000000 0x00000063"])])
    }

    @Test(arguments: [("20123456 270F\nset gold to 9", "2"), ("201234567 1", "1"), ("20123456", "1"), ("_C0 Name only", "0"), ("", "0")])
    func whatIsNotCodeIsToldByItsLine(code: String, line: String) {
        #expect { try PSPCheatFile.entries(name: "A", code: code) } throws: { ($0 as? Reason)?.details["line"] == line }
    }

    @Test func aFileMadeElsewhereKeepsEverything() {
        let text = "_S ULUS-10041\n_G Lantern\n_C1 Wallet\n# all of it\n_L 0x20123456 0x00000001\n_C0 Wallet\n_L 0x20123456 0x00000002\n"
        let file = PSPCheatFile(text)
        #expect(file.text(for: "ULUS10041") == text)
        #expect(file.choices.map(\.id) == ["Wallet", "Wallet#2"])
    }

    @Test func aNameIsGivenOnce() async throws {
        let cheats = PSPCheats(files: FakeSharedFiles())
        let draft = CheatDraft(name: "Wallet", code: "20123456 1")
        try await cheats.save(draft, replacing: nil, of: Self.title, build: Self.build)
        await #expect(throws: Reason.cheatNameTaken) { try await cheats.save(draft, replacing: nil, of: Self.title, build: Self.build) }
        try await cheats.save(draft, replacing: "Wallet", of: Self.title, build: Self.build)
    }
}
