import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooConsole

@Suite
struct AmiiboTests {
    static let figures = Data("""
    {"amiibos": {"0x0123000000450702": {"name": "Made-Up Hero"}, "0x0123000100460702": {"name": "Made-Up Hero - Winter"}, "0x09990000007a0c02": {"name": "A: Rival/Friend"}},
     "amiibo_series": {"0x07": "Made-Up Series", "0x0c": "Other Series"}}
    """.utf8)
    static let games = Data("""
    {"amiibos": {"0x0123000000450702": {"games3DS": [{"gameID": ["0004000000000001"]}], "gamesSwitch": [{"gameName": "Made-Up Game", "gameID": ["0100000000001234", "0100000000005678"]}]},
                 "0x09990000007a0c02": {"gamesSwitch2": [{"gameID": ["0100000000001234"]}]}}}
    """.utf8)

    static func library(_ web: CheatTests.Web, clock: CheatTests.Clock = CheatTests.Clock()) -> (ConsoleAmiibo, FakeSharedFiles, URL) {
        let files = FakeSharedFiles()
        let cache = files.root.appendingPathComponent("cache", isDirectory: true)
        return (ConsoleAmiibo(files: files, cache: cache, web: web.source) { clock.now }, files, cache)
    }

    @Test
    func anImageMadeForAFigureReadsAsThatFigure() throws {
        let image = try #require(AmiiboDump.make(figure: "0123000000450702"))
        #expect(image.count == 540)
        #expect(AmiiboDump.figure(of: image) == "0123000000450702")
        #expect(AmiiboDump.make(figure: "0123000000450702") == image)
        #expect(AmiiboDump.make(figure: "0123000100460702") != image)
        #expect(Array(image[0x0C..<0x10]) == [0xF1, 0x10, 0xFF, 0xEE])
        #expect(image[3] == 0x88 ^ image[0] ^ image[1] ^ image[2])
        #expect(AmiiboDump.make(figure: "0123000000450701") == nil)
        #expect(AmiiboDump.figure(of: Data(repeating: 0, count: 540)) == nil)
        #expect(AmiiboDump.figure(of: image.prefix(100)) == nil)
    }

    @Test
    func figuresThatShareANameAndSeriesAreToldApart() {
        let figures = AmiiboSource.figures(in: Data("""
        {"amiibos": {"0x0123000100450702": {"name": "Twin"}, "0x0123000000460702": {"name": "Twin"}, "0x0999000000470702": {"name": "Single"}},
         "amiibo_series": {"0x07": "Made-Up Series"}, "types": {"0x00": "Figure", "0x01": "Card"}}
        """.utf8))
        #expect(Set(figures.map(\.series)) == ["Made-Up Series"])
        #expect(figures.map(\.detail) == ["Made-Up Series", "Made-Up Series · Figure 0046", "Made-Up Series · Card 0045"])
    }

    @Test
    func theCatalogIsFetchedOnceADayAndMarksAGamesFigures() async throws {
        let web = CheatTests.Web(), clock = CheatTests.Clock()
        web.answers = [.file(Self.figures, mark: "a"), .file(Self.games, mark: "b"), .unchanged, .unchanged]
        let (library, files, _) = Self.library(web, clock: clock)
        defer { try? FileManager.default.removeItem(at: files.root) }

        #expect(await library.catalog(for: nil) == AmiiboCatalog())
        try await library.fetchCatalog(anew: false)
        try await library.fetchCatalog(anew: false)
        #expect(web.asked.count == 2)
        let catalog = await library.catalog(for: "0100000000001234")
        #expect(catalog.figures.map(\.name) == ["A: Rival/Friend", "Made-Up Hero", "Made-Up Hero - Winter"])
        #expect(catalog.figures.map(\.series) == ["Other Series", "Made-Up Series", "Made-Up Series"])
        #expect(catalog.figures[1].picture?.absoluteString.hasSuffix("/images/icon_01230000-00450702.png") == true)
        #expect(catalog.forGame == ["0123000000450702", "09990000007a0c02"])
        #expect(catalog.games == [AmiiboGame(id: "0100000000001234", name: "Made-Up Game"), AmiiboGame(id: "0100000000005678", name: "Made-Up Game")])
        #expect(catalog.checked == clock.now)
        #expect(await library.catalog(for: "0100000000009999").forGame.isEmpty)

        clock.now += 25 * 3600
        try await library.fetchCatalog(anew: false)
        #expect(web.asked.map(\.mark) == [nil, nil, "a", "b"])
        #expect(await library.catalog(for: nil).figures.count == 3)
    }

    @Test
    func theCollectionHoldsFiguresFromTheCatalogAndFilesOfThePlayersOwn() async throws {
        let web = CheatTests.Web(), clock = CheatTests.Clock()
        web.answers = [.file(Self.figures, mark: nil), .file(Self.games, mark: nil)]
        let (library, files, _) = Self.library(web, clock: clock)
        defer { try? FileManager.default.removeItem(at: files.root) }
        try await library.fetchCatalog(anew: false)

        let rival = try await library.add("09990000007a0c02")
        #expect(rival.id == "A  Rival Friend.bin")
        #expect(rival.name == "A: Rival/Friend")
        #expect(AmiiboDump.figure(of: try Data(contentsOf: rival.file)) == "09990000007a0c02")
        #expect(try await library.overlays(for: "0100000000001234", build: "build").first == LaunchOverlay(entry: "amiibo", role: .amiibo, location: rival.file.deletingLastPathComponent()))
        #expect(try await library.add("09990000007a0c02").id == rival.id)
        await #expect(throws: Reason.notFound) { try await library.add("0000000000000002") }

        let own = files.root.appendingPathComponent("My Hero.bin")
        try #require(AmiiboDump.make(figure: "0123000000450702")).write(to: own)
        clock.now += 60
        let hero = try await library.add(file: own)
        await library.used(hero.id)
        #expect(hero.figure?.name == "Made-Up Hero")
        let unknown = files.root.appendingPathComponent("Unknown.bin")
        try #require(AmiiboDump.make(figure: "0777000000010002")).write(to: unknown)
        #expect(try await library.add(file: unknown).name == "Unknown")
        let notes = files.root.appendingPathComponent("notes.bin")
        try Data("hello".utf8).write(to: notes)
        await #expect(throws: Reason.notAmiibo) { try await library.add(file: notes) }

        clock.now += 60
        await library.used(rival.id)
        #expect(try await library.collection().first?.id == rival.id)
        #expect(try await library.collection().count == 3)
        try await library.remove(rival.id)
        #expect(try await library.collection().map(\.id).contains(rival.id) == false)
    }

    @Test
    func aFigureIsNamedAsPlayersKnowItAndAClashAddsWhatTellsItApart() async throws {
        let web = CheatTests.Web()
        web.answers = [.file(Self.figures, mark: nil), .file(Self.games, mark: nil)]
        let (library, files, _) = Self.library(web)
        defer { try? FileManager.default.removeItem(at: files.root) }
        try await library.fetchCatalog(anew: false)
        let folder = try await files.folder("Amiibo")
        try Data("not a figure".utf8).write(to: folder.appendingPathComponent("made-up hero.bin"))

        let hero = try await library.add("0123000000450702")
        #expect(hero.id == "Made-Up Hero (Made-Up Series).bin")
        #expect(try await library.add("0123000100460702").id == "Made-Up Hero - Winter.bin")
        #expect(try Data(contentsOf: folder.appendingPathComponent("made-up hero.bin")) == Data("not a figure".utf8))

        let own = files.root.appendingPathComponent("Made-Up Hero - Winter.bin")
        try #require(AmiiboDump.make(figure: "0123000100460702")).write(to: own)
        #expect(try await library.add(file: own).id == "Made-Up Hero - Winter (0123000100460702).bin")
        #expect(try await library.add(file: own).id == "Made-Up Hero - Winter (0123000100460702) 2.bin")
        try Data("my own".utf8).write(to: folder.appendingPathComponent("Made-Up Hero - Winter (0123000100460702) 3.bin"))
        #expect(try await library.add(file: own).id == "Made-Up Hero - Winter (0123000100460702) 4.bin")
        #expect(try Data(contentsOf: folder.appendingPathComponent("Made-Up Hero - Winter (0123000100460702) 3.bin")) == Data("my own".utf8))
        #expect(try await library.collection().count == 5)
    }

    @Test
    func aLongCollectionsMenuLeadsWithTheGamesFranchiseWhenTheCatalogLacksTheGame() async throws {
        let line = (0..<26).map { "\"0x01230000\(String(format: "%04x", $0))0702\": {\"name\": \"Figure \($0)\"}" }
        let figures = Data("""
        {"amiibos": {"0x4560000001000c02": {"name": "Quester"}, \(line.joined(separator: ", "))},
         "amiibo_series": {"0x07": "Made-Up Series", "0x0c": "Other Series"}, "game_series": {"0x456": "The Made-Up Quest", "0x012": "Someone Else"}}
        """.utf8)
        let web = CheatTests.Web()
        web.answers = [.file(figures, mark: nil), .file(Self.games, mark: nil)]
        let (library, files, _) = Self.library(web)
        defer { try? FileManager.default.removeItem(at: files.root) }
        await library.use { $0 == "0100000000009999" ? "The Made-Up Quest™: Second Try" : "The Made-Up Questions" }
        try await library.fetchCatalog(anew: false)
        #expect(await library.catalog(for: "0100000000009999").family == AmiiboFamily(franchise: "The Made-Up Quest", figures: ["4560000001000c02"]))
        #expect(await library.catalog(for: "0100000000008888").family == nil)

        _ = try await library.add("4560000001000c02")
        let short = try #require(try await library.overlays(for: "0100000000009999", build: "build").first { $0.role == .amiiboMenu })
        #expect(!FileManager.default.fileExists(atPath: short.location.path))
        for number in 0..<26 { _ = try await library.add("01230000\(String(format: "%04x", number))0702") }
        let menu = try #require(try await library.overlays(for: "0100000000009999", build: "build").first { $0.role == .amiiboMenu })
        let rows = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: menu.location)) as? [[String: Any]])
        #expect(rows[0]["heading"] as? String == "The Made-Up Quest")
        #expect(rows[1]["item"] as? String == "Quester.bin")
        #expect(rows.count == 3 && rows[2]["menu"] as? String == "Made-Up Series")
        #expect((rows[2]["rows"] as? [[String: Any]])?.count == 2)
    }
}
