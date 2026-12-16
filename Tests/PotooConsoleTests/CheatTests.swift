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
        #expect(file.choices == [CheatFile.Entry(key: "Run Fast", name: "Run Fast"), CheatFile.Entry(key: "Run Fast #2", name: "Run Fast")])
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
