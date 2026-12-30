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

    final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var held: [URL: (data: Data, mark: String)] = [:]
        private var unreachable: Set<URL> = []
        private var log: [(url: URL, mark: String?)] = []

        var asked: [(url: URL, mark: String?)] {
            lock.withLock { log }
        }

        func put(_ text: String, mark: String, _ document: CheatCollection.Document, of collection: Int = 0) {
            lock.withLock { held[CheatTests.url(document, of: collection)] = (Data(text.utf8), mark) }
        }

        func cut(_ document: CheatCollection.Document, of collection: Int) {
            lock.withLock { _ = unreachable.insert(CheatTests.url(document, of: collection)) }
        }

        func cutAll() {
            for collection in CheatCollection.all.indices {
                for document in CheatCollection.Document.allCases { cut(document, of: collection) }
            }
        }

        var source: WebSource {
            WebSource { [self] url, mark throws(Reason) in
                let (file, isCut) = lock.withLock {
                    log.append((url, mark))
                    return (held[url], unreachable.contains(url))
                }
                if isCut { throw .offline }
                guard let file else { return .missing }
                return file.mark == mark ? .unchanged : .file(file.data, mark: file.mark)
            }
        }
    }

    static func url(_ document: CheatCollection.Document, of collection: Int) -> URL {
        CheatCollection.all[collection].url(of: document, for: title)
    }

    static func asks(_ web: Server, for document: CheatCollection.Document, of collection: Int) -> [String?] {
        web.asked.filter { $0.url == url(document, of: collection) }.map(\.mark)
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
    func aLongListIsFoldedByTheFilesSectionsForTheGamesMenuToo() async throws {
        let files = FakeSharedFiles()
        defer { try? FileManager.default.removeItem(at: files.root) }
        let sections = ["Health", "Money"].enumerated().map { place, section in
            (["[--SectionStart:\(section)--]"] + (0..<13).map { "[\(section) \($0)]\\n04000000 0000\(place)\(String(format: "%03x", $0)) 00000001" } + ["[--SectionEnd:\(section)--]"])
        }.flatMap { $0 }.map { "\"\($0.components(separatedBy: "\\n")[0])\": \"\($0)\\n\"" }
        let web = Server()
        web.put("{\"0A1B2C3D4E5F6071\": {\(sections.joined(separator: ", "))}}", mark: "a", .cheats)
        let cheats = ConsoleCheats(files: files, web: web.source)
        try await cheats.fetch(Self.title, anew: false)
        let list = try await cheats.cheats(of: Self.title, build: Self.build).cheats
        #expect(list.count == 26 && Set(list.map(\.section)) == ["Health", "Money"])
        #expect(list.folded.map(\.items.count) == [13, 13])
        let menu = files.root.appendingPathComponent("Cheats/0100000000001234/0A1B2C3D4E5F6071.menu.json")
        let rows = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: menu)) as? [[String: Any]])
        #expect(rows.map { $0["menu"] as? String } == ["Health", "Money"])
    }

    @Test
    func aTypedCheatIsCheckedTheWayTheEngineCutsWords() throws {
        let entry = try CheatFile.entry(name: "  Big Wallet ", code: "\n04000000 00123456 0000270f\n  0400000000123460 00000001  \n")
        #expect(entry.text == "[Big Wallet]\n04000000 00123456 0000270F\n0400000000123460 00000001\n")
        #expect(throws: Reason.cheatCodeInvalid.with(["line": "2", "example": CheatFile.codeExample])) { try CheatFile.entry(name: "A", code: "04000000 00123456 0000270F\n0400000 00123456") }
        #expect(throws: Reason.cheatCodeInvalid.with(["line": "1", "example": CheatFile.codeExample])) { try CheatFile.entry(name: "A", code: "set gold to 9999") }
        #expect(throws: Reason.cheatCodeInvalid.with(["line": "0"])) { try CheatFile.entry(name: "A", code: " \n") }
        #expect(throws: Reason.cheatNameInvalid) { try CheatFile.entry(name: " ", code: "04000000 00123456 0000270F") }
        #expect(throws: Reason.cheatNameInvalid) { try CheatFile.entry(name: "A [new]", code: "04000000 00123456 0000270F") }
    }

    @Test
    func thePlayersOwnCheatsStayThroughAFetchAndStandForTheCollections() async throws {
        let files = FakeSharedFiles()
        defer { try? FileManager.default.removeItem(at: files.root) }
        let web = Server()
        web.put(Self.collection, mark: "a", .cheats)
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

        var list = try await cheats.cheats(of: Self.title, build: Self.build).cheats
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
        list = try await cheats.cheats(of: Self.title, build: Self.build).cheats
        #expect(list.map(\.id) == ["Moon Jump \u{e0a2}", "Full Health"])
        #expect(list.map(\.isOwn) == [false, false])
        #expect(list.map(\.isOn) == [false, true])
        #expect(list[1].code == "04000000 00000030 00000003")
    }

    @Test
    func cheatsBehindTheOtherDevicesStillPlayAndAreNeverWrittenOver() async throws {
        let files = FakeSharedFiles()
        defer { try? FileManager.default.removeItem(at: files.root) }
        let cheats = ConsoleCheats(files: files, web: Server().source)
        try await cheats.save(CheatDraft(name: "Big Wallet", code: "04000000 00000050 0000270F"), replacing: nil, of: Self.title, build: Self.build)
        files.fallBehind()

        await #expect(throws: Reason.cloudUnavailable) { try await cheats.turn("Big Wallet", on: true, of: Self.title, build: Self.build) }
        await #expect(throws: Reason.cloudUnavailable) { try await cheats.remove("Big Wallet", of: Self.title, build: Self.build) }
        await #expect(throws: Reason.cloudUnavailable) { try await cheats.fetch(Self.title, anew: true) }
        #expect(try await cheats.cheats(of: Self.title, build: Self.build).cheats.map(\.isOn) == [false])
        #expect(try await cheats.overlays(for: Self.title, build: Self.build).count == 1)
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
    func aFolderThatCantBeReadIsAnErrorAndNotAnEmptyList() async throws {
        let files = FakeSharedFiles(failure: .cloudUnavailable)
        let cheats = ConsoleCheats(files: files, web: Server().source)
        let unreadable = Reason.cheatsUnreadable.with(["cause": Reason.cloudUnavailable.code])
        await #expect(throws: unreadable) { try await cheats.cheats(of: Self.title, build: Self.build) }
        await #expect(throws: unreadable) { try await cheats.overlays(for: Self.title, build: Self.build) }
        let amiibo = ConsoleAmiibo(files: files, cache: files.root, web: Server().source)
        await #expect(throws: Reason.amiiboUnreadable.with(["cause": Reason.cloudUnavailable.code])) { try await amiibo.collection() }
    }

    @Test
    func fetchesOnceADayAndKeepsChoicesBesideTheFiles() async throws {
        let files = FakeSharedFiles()
        defer { try? FileManager.default.removeItem(at: files.root) }
        let web = Server(), clock = Clock()
        web.put(Self.collection, mark: "\"v1\"", .cheats)
        let cheats = ConsoleCheats(files: files, web: web.source) { clock.now }
        let everyFile = CheatCollection.all.count * CheatCollection.Document.allCases.count

        #expect(try await cheats.cheats(of: Self.title, build: Self.build) == CheatList(codeExample: CheatFile.codeExample))
        #expect(try await cheats.overlays(for: Self.title, build: Self.build).isEmpty)
        try await cheats.fetch(Self.title, anew: false)
        try await cheats.fetch(Self.title, anew: false)
        #expect(web.asked.count == everyFile)
        #expect(Self.url(.cheats, of: 0).absoluteString.hasSuffix("/cheats/0100000000001234.json"))
        #expect(Self.url(.versions, of: 1).absoluteString.hasSuffix("/versions/0100000000001234.json"))

        var list = try await cheats.cheats(of: Self.title, build: Self.build)
        #expect(list.cheats.map(\.name) == ["Moon Jump X", "Full Health"])
        #expect(list.cheats.map(\.id) == ["Moon Jump \u{e0a2}", "Full Health"])
        #expect(list.cheats.allSatisfy { !$0.isOn })
        #expect(list.checked == clock.now)
        #expect(list.sources == [CheatCollection.all[0].source])

        try await cheats.turn("Full Health", on: true, of: Self.title, build: Self.build)
        await #expect(throws: Reason.notFound) { try await cheats.turn("Other Build", on: true, of: Self.title, build: Self.build) }
        list = try await cheats.cheats(of: Self.title, build: Self.build)
        #expect(list.cheats.map(\.isOn) == [false, true])
        let folder = files.root.appendingPathComponent("Cheats/0100000000001234")
        #expect(try String(contentsOf: folder.appendingPathComponent("0A1B2C3D4E5F6071.enabled"), encoding: .utf8) == "Full Health\n")
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("FFFFFFFFFFFFFFFF.txt").path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("collections/switch-cheats-db/FFFFFFFFFFFFFFFF.txt").path))
        #expect(try await cheats.overlays(for: Self.title, build: Self.build) == [LaunchOverlay(entry: "cheats", role: .cheats, location: folder)])

        clock.now += 25 * 3600
        try await cheats.fetch(Self.title, anew: false)
        #expect(web.asked.count == 2 * everyFile)
        #expect(Self.asks(web, for: .cheats, of: 0) == [nil, "\"v1\""])
        #expect(try await cheats.cheats(of: Self.title, build: Self.build).cheats.map(\.isOn) == [false, true])

        web.cutAll()
        let unreached = Reason.offline.with(["sources": CheatCollection.all.map(\.source.name).joined(separator: ", "), "kept": String(Int(clock.now.timeIntervalSince1970))])
        await #expect(throws: unreached) { try await cheats.fetch(Self.title, anew: true) }
        #expect(try await cheats.cheats(of: Self.title, build: Self.build).cheats.count == 2)
    }

    @Test
    func aGameTheCollectionsLackHasNoCheatsAndIsNotAskedAgainThatDay() async throws {
        let files = FakeSharedFiles()
        defer { try? FileManager.default.removeItem(at: files.root) }
        let web = Server()
        let cheats = ConsoleCheats(files: files, web: web.source)
        try await cheats.fetch(Self.title, anew: false)
        try await cheats.fetch(Self.title, anew: false)
        #expect(web.asked.count == CheatCollection.all.count * CheatCollection.Document.allCases.count)
        let list = try await cheats.cheats(of: Self.title, build: Self.build)
        #expect(list.cheats.isEmpty && list.checked != nil && list.sources.isEmpty && list.otherBuilds.isEmpty)
    }

    @Test
    func collectionsMergePerBuildWithoutRepeatsAndNameTheVersionsThatHaveCheats() async throws {
        let files = FakeSharedFiles()
        defer { try? FileManager.default.removeItem(at: files.root) }
        let web = Server()
        web.put("""
        {"0A1B2C3D4E5F6071": {"[Full Health]": "[Full Health]\\n04000000 0000003A 0000000F\\n", "[Moon Jump]": "[Moon Jump]\\n04000000 00000020 00000002\\n"}}
        """, mark: "a1", .cheats, of: 0)
        web.put("""
        {"0": "1111111111111111", "65536": "3333333333333333", "131072": "0A1B2C3D4E5F6071", "latest": 131072, "title": "Made-Up Game"}
        """, mark: "a1", .versions, of: 0)
        let second = """
        {"0A1B2C3D4E5F60719999999999999999999999990000000000000000000000": {"[Infinite Health]": "[Infinite Health]\\n04000000  0000003a 0000000f\\n", "[Big Jump]": "[Big Jump]\\n04000000 00000060 00000006\\n"}, \
        "0A1B2C3D4E5F6071": {"[Fly]": "[Fly]\\n04000000 00000070 00000007\\n"}, \
        "0100000000001234": {"[Not A Build]": "[Not A Build]\\n04000000 00000080 00000008\\n"}, \
        "1111111111111111": {"[Old Cheat]": "[Old Cheat]\\n04000000 00000090 00000009\\n"}, \
        "2222222222222222": {"[Credits]": "[Credits]\\n\\n"}, "attribution": {"notes.txt": "thanks"}}
        """
        web.put(second, mark: "b1", .cheats, of: 1)
        let cheats = ConsoleCheats(files: files, web: web.source)
        let folder = files.root.appendingPathComponent("Cheats/0100000000001234")

        try await cheats.fetch(Self.title, anew: false)
        var list = try await cheats.cheats(of: Self.title, build: Self.build)
        #expect(list.cheats.map(\.id) == ["Full Health", "Moon Jump", "Big Jump", "Fly"])
        #expect(list.sources == CheatCollection.all.map(\.source))
        #expect(list.otherBuilds == [CheatBuild(build: "1111111111111111", version: 0)])
        let engineFile = try String(contentsOf: folder.appendingPathComponent("0A1B2C3D4E5F6071.txt"), encoding: .utf8)
        #expect(!engineFile.contains("Infinite Health") && !engineFile.contains("Not A Build"))
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("0100000000001234.txt").path))

        web.put(second.replacingOccurrences(of: "\"1111111111111111\"", with: "\"4444444444444444\""), mark: "b2", .cheats, of: 1)
        web.cut(.cheats, of: 0)
        var failure: Reason?
        do throws(Reason) { try await cheats.fetch(Self.title, anew: true) } catch { failure = error }
        #expect(failure?.code == Reason.offline.code)
        #expect(failure?.details["sources"] == CheatCollection.all[0].source.name)
        #expect(failure?.details["kept"].flatMap(Int.init) != nil)
        list = try await cheats.cheats(of: Self.title, build: Self.build)
        #expect(list.cheats.map(\.id) == ["Full Health", "Moon Jump", "Big Jump", "Fly"])
        #expect(list.otherBuilds == [CheatBuild(build: "4444444444444444")])
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("1111111111111111.txt").path))
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("collections/nx-cheats-db/1111111111111111.txt").path))
    }
}
