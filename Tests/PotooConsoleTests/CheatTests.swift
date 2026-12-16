import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooConsole

@Suite
struct CheatTests {
    static let title: TitleID = "0100000000001234"
    static let build: GameBuildID = "0a1b2c3d4e5f60718293a4b5c6d7e8f9"
    static let collection = """
    {"0A1B2C3D4E5F6071": {"[Made-Up Game 1.0]": "[Made-Up Game 1.0]\\n\\n", "{Base}": "{Base}\\n04000000 00000010 00000001\\n", \
    "[Moon Jump \\ue0a2]": "[Moon Jump \\ue0a2]\\n04000000 00000020 00000002\\n", "[Full Health]": "[Full Health]\\n04000000 00000030 00000003\\n"}, \
    "FFFFFFFFFFFFFFFF": {"[Other Build]": "[Other Build]\\n04000000 00000040 00000004\\n"}, "attribution": {"notes.txt": "thanks"}}
    """

    final class Web: @unchecked Sendable {
        var answers: [WebAnswer] = []
        var asked: [(url: URL, mark: String?)] = []
        var source: WebSource {
            WebSource { [self] url, mark throws(Reason) in
                asked.append((url, mark))
                guard !answers.isEmpty else { throw .offline }
                return answers.removeFirst()
            }
        }
    }

    final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_000_000)
    }

    @Test
    func readsChoicesTheWayTheEngineNamesThem() {
        let file = CheatFile("""
        prose before any header is ignored
        [Credits: someone]
        {Always On}
        04000000 00000010 00000001
        [Run Fast] 0400000000000020 00000002
        [Run Fast]
        04000000 00000030 00000003
        [--SectionStart:More--]
        [Broken] not code
        """)
        #expect(file.choices.map(\.key) == ["Run Fast", "Run Fast #2"])
        #expect(file.choices.map(\.entry.code) == ["0400000000000020 00000002", "04000000 00000030 00000003"])
        #expect(CheatFile(file.text).entries == file.entries)
    }

    @Test
    func aTypedCheatIsCheckedTheWayTheEngineCutsWords() throws {
        let entry = try CheatFile.entry(name: "  Big Wallet ", code: "\n04000000 00123456 0000270f\n  0400000000123460 00000001  \n")
        #expect(entry.text == "[Big Wallet]\n04000000 00123456 0000270F\n0400000000123460 00000001\n")
        #expect(throws: Reason.cheatCodeInvalid.with(["line": "2"])) { try CheatFile.entry(name: "A", code: "04000000 00123456 0000270F\n0400000 00123456") }
        #expect(throws: Reason.cheatCodeInvalid.with(["line": "1"])) { try CheatFile.entry(name: "A", code: "set gold to 9999") }
        #expect(throws: Reason.cheatCodeInvalid.with(["line": "0"])) { try CheatFile.entry(name: "A", code: " \n") }
        #expect(throws: Reason.cheatNameInvalid) { try CheatFile.entry(name: " ", code: "04000000 00123456 0000270F") }
        #expect(throws: Reason.cheatNameInvalid) { try CheatFile.entry(name: "A [new]", code: "04000000 00123456 0000270F") }
    }

    @Test
    func thePlayersOwnCheatsStayThroughAFetchAndStandForTheCollections() async throws {
        let files = FakeSharedFiles()
        defer { try? FileManager.default.removeItem(at: files.root) }
        let web = Web()
        web.answers = [.file(Data(Self.collection.utf8), mark: "a"), .file(Data(Self.collection.utf8), mark: "b")]
        let cheats = ConsoleCheats(files: files, web: web.source)
        let engineFile = files.root.appendingPathComponent("Cheats/0100000000001234/0A1B2C3D4E5F6071.txt")

        try await cheats.save(CheatDraft(name: "Big Wallet", code: "04000000 00000050 0000270F"), replacing: nil, of: Self.title, build: Self.build)
        #expect(try String(contentsOf: engineFile, encoding: .utf8) == "[Big Wallet]\n04000000 00000050 0000270F\n")
        try await cheats.fetch(Self.title, anew: false)
        try await cheats.turn("Full Health", on: true, of: Self.title, build: Self.build)
        try await cheats.turn("Big Wallet", on: true, of: Self.title, build: Self.build)

        try await cheats.save(CheatDraft(name: "Full Health", code: "04000000 00000030 00000063"), replacing: "Full Health", of: Self.title, build: Self.build)
        await #expect(throws: Reason.cheatNameTaken) { try await cheats.save(CheatDraft(name: "Full Health", code: "04000000 00000030 00000001"), replacing: nil, of: Self.title, build: Self.build) }
        await #expect(throws: Reason.cheatNameTaken) { try await cheats.save(CheatDraft(name: "Base", code: "04000000 00000030 00000001"), replacing: "Big Wallet", of: Self.title, build: Self.build) }
        try await cheats.save(CheatDraft(name: "Bigger Wallet", code: "04000000 00000050 000F423F"), replacing: "Big Wallet", of: Self.title, build: Self.build)
        try await cheats.fetch(Self.title, anew: true)

        var list = await cheats.cheats(of: Self.title, build: Self.build).cheats
        #expect(list.map(\.id) == ["Moon Jump \u{e0a2}", "Full Health", "Bigger Wallet"])
        #expect(list.map(\.isOwn) == [false, true, true])
        #expect(list.map(\.isOn) == [false, true, true])
        #expect(list[1].code == "04000000 00000030 00000063")
        let text = try String(contentsOf: engineFile, encoding: .utf8)
        #expect(text.contains("{Base}\n04000000 00000010 00000001") && text.contains("[Full Health]\n04000000 00000030 00000063") && !text.contains("00000003"))
        #expect(text.hasSuffix("[Bigger Wallet]\n04000000 00000050 000F423F\n"))

        await #expect(throws: Reason.notFound) { try await cheats.remove("Moon Jump \u{e0a2}", of: Self.title, build: Self.build) }
        try await cheats.remove("Full Health", of: Self.title, build: Self.build)
        try await cheats.remove("Bigger Wallet", of: Self.title, build: Self.build)
        list = await cheats.cheats(of: Self.title, build: Self.build).cheats
        #expect(list.map(\.id) == ["Moon Jump \u{e0a2}", "Full Health"])
        #expect(list.map(\.isOwn) == [false, false])
        #expect(list.map(\.isOn) == [false, true])
        #expect(list[1].code == "04000000 00000030 00000003")
    }

    @Test
    func keepsTheOrderMembersWereWrittenIn() throws {
        let value = try #require(OrderedValue(json: Data(#"{"b": "1", "a": {"z": "é\n", "y": [1, {"k": null}]}, "c": true}"#.utf8)))
        #expect(value.members.map(\.key) == ["b", "a", "c"])
        #expect(value.members[1].value.members.map(\.key) == ["z", "y"])
        #expect(value.members[1].value.members[0].value == .string("é\n"))
        #expect(OrderedValue(json: Data(#"{"a": "#.utf8)) == nil)
    }

    @Test
    func fetchesOnceADayAndKeepsChoicesBesideTheFiles() async throws {
        let files = FakeSharedFiles()
        defer { try? FileManager.default.removeItem(at: files.root) }
        let web = Web(), clock = Clock()
        web.answers = [.file(Data(Self.collection.utf8), mark: "\"v1\""), .unchanged]
        let cheats = ConsoleCheats(files: files, web: web.source) { clock.now }

        #expect(await cheats.cheats(of: Self.title, build: Self.build) == CheatList())
        #expect(try await cheats.overlays(for: Self.title, build: Self.build).isEmpty)
        try await cheats.fetch(Self.title, anew: false)
        try await cheats.fetch(Self.title, anew: false)
        #expect(web.asked.count == 1)
        #expect(web.asked[0].url.absoluteString.hasSuffix("/cheats/0100000000001234.json"))

        var list = await cheats.cheats(of: Self.title, build: Self.build)
        #expect(list.cheats.map(\.name) == ["Moon Jump X", "Full Health"])
        #expect(list.cheats.map(\.id) == ["Moon Jump \u{e0a2}", "Full Health"])
        #expect(list.cheats.allSatisfy { !$0.isOn })
        #expect(list.checked == clock.now)

        try await cheats.turn("Full Health", on: true, of: Self.title, build: Self.build)
        await #expect(throws: Reason.notFound) { try await cheats.turn("Other Build", on: true, of: Self.title, build: Self.build) }
        list = await cheats.cheats(of: Self.title, build: Self.build)
        #expect(list.cheats.map(\.isOn) == [false, true])
        let folder = files.root.appendingPathComponent("Cheats/0100000000001234")
        #expect(try String(contentsOf: folder.appendingPathComponent("0A1B2C3D4E5F6071.enabled"), encoding: .utf8) == "Full Health\n")
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("FFFFFFFFFFFFFFFF.txt").path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("collection/FFFFFFFFFFFFFFFF.txt").path))
        #expect(try await cheats.overlays(for: Self.title, build: Self.build) == [LaunchOverlay(entry: "cheats", role: .cheats, location: folder)])

        clock.now += 25 * 3600
        try await cheats.fetch(Self.title, anew: false)
        #expect(web.asked.count == 2)
        #expect(web.asked[1].mark == "\"v1\"")
        #expect(await cheats.cheats(of: Self.title, build: Self.build).cheats.map(\.isOn) == [false, true])

        await #expect(throws: Reason.offline) { try await cheats.fetch(Self.title, anew: true) }
        #expect(await cheats.cheats(of: Self.title, build: Self.build).cheats.count == 2)
    }

    @Test
    func aGameTheCollectionLacksHasNoCheatsAndIsNotAskedAgainThatDay() async throws {
        let files = FakeSharedFiles()
        defer { try? FileManager.default.removeItem(at: files.root) }
        let web = Web()
        web.answers = [.missing]
        let cheats = ConsoleCheats(files: files, web: web.source)
        try await cheats.fetch(Self.title, anew: false)
        try await cheats.fetch(Self.title, anew: false)
        #expect(web.asked.count == 1)
        let list = await cheats.cheats(of: Self.title, build: Self.build)
        #expect(list.cheats.isEmpty && list.checked != nil)
    }
}
