import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooAppModel

@MainActor
struct AmiiboModelTests {
    static let hero = AmiiboFigure(id: "0123000000450702", name: "Made-Up Hero", series: "Made-Up Series")
    static let rival = AmiiboFigure(id: "09990000007a0c02", name: "Rival", series: "Other Series")

    @Test
    func aGamesFiguresStayListedForItOnceTheCollectionHoldsThem() async {
        let library = FakeAmiiboLibrary(source: [Self.hero, Self.rival], uses: ["0100000000001234": [Self.rival.id]])
        let model = AmiiboModel(title: "0100000000001234", library: library)
        await model.load()
        #expect(model.forGame.map(\.figure) == [Self.rival] && model.forGame.allSatisfy { $0.owned == nil })
        #expect(model.missingForGame == [Self.rival])
        #expect(model.others == [Self.hero])
        #expect(model.owned.isEmpty)

        await model.generate(Self.rival)
        #expect(model.forGame.map(\.owned?.figure) == [Self.rival])
        #expect(model.missingForGame.isEmpty)
        #expect(model.owned.isEmpty)
        #expect(model.scanned == nil)

        model.search = "series"
        #expect(model.forGame.map(\.figure) == [Self.rival])
        #expect(model.others == [Self.hero])
        model.search = "made-up"
        #expect(model.forGame.isEmpty)
        #expect(model.others == [Self.hero])
    }

    @Test
    func anotherGameStillListsAndGeneratesWhatItReadsFromTheSharedCollection() async throws {
        let third = AmiiboFigure(id: "0555000000010002", name: "Third", series: "Other Series")
        let library = FakeAmiiboLibrary(source: [Self.hero, Self.rival, third], uses: ["0100000000001234": [Self.rival.id, third.id], "0100000000005678": [Self.rival.id, Self.hero.id]])
        let first = AmiiboModel(title: "0100000000001234", library: library)
        await first.load()
        await first.generateMissing()
        #expect(first.missingForGame.isEmpty && first.generating == nil)

        let second = AmiiboModel(title: "0100000000005678", library: library)
        await second.load()
        #expect(second.forGame.map(\.figure.name) == ["Made-Up Hero", "Rival"])
        #expect(second.forGame.map { $0.owned != nil } == [false, true])
        #expect(second.missingForGame == [Self.hero])
        #expect(second.owned.map(\.name) == ["Third"])
        second.search = "nothing matches"
        await second.generateMissing()
        second.search = ""
        #expect(second.missingForGame.isEmpty && second.forGame.allSatisfy { $0.owned != nil })
        #expect(Set(try await library.collection().map(\.name)) == ["Made-Up Hero", "Rival", "Third"])
    }

    @Test
    func pickingAGameNarrowsTheCatalogToItsFigures() async {
        let library = FakeAmiiboLibrary(source: [Self.hero, Self.rival], uses: ["0100000000001234": [Self.rival.id], "0100000000005678": [Self.hero.id]])
        let model = AmiiboModel(title: nil, library: library)
        await model.load()
        #expect(model.games.others.map(\.id) == ["0100000000001234", "0100000000005678"])
        #expect(model.forGame.isEmpty && model.others.count == 2)
        await model.pick("0100000000001234")
        #expect(model.forGame.map(\.figure) == [Self.rival] && model.others.isEmpty)
        await model.generateMissing()
        #expect(model.forGame.map(\.owned?.name) == ["Rival"] && model.owned.isEmpty)
        await model.pick(nil)
        #expect(model.owned.map(\.name) == ["Rival"] && model.others == [Self.hero])
    }

    @Test
    func whileAGameCanReadOneChoosingOrGeneratingAnAmiiboHoldsItToTheReader() async throws {
        let library = FakeAmiiboLibrary(source: [Self.hero, Self.rival], uses: ["0100000000001234": [Self.rival.id, Self.hero.id]])
        var held: [String] = []
        var answer: Reason?
        let model = AmiiboModel(title: "0100000000001234", library: library) { file async throws(Reason) in
            if let answer { throw answer }
            held.append(file.lastPathComponent)
        }
        await model.load()
        #expect(model.canScan)
        await model.generate(Self.rival)
        #expect(held == ["Rival.bin"] && model.scanned?.name == "Rival")

        await model.generate(Self.hero)
        let rival = try #require(model.forGame.first { $0.figure == Self.rival }?.owned)
        answer = .busy
        await model.scan(rival)
        #expect(model.failure == .busy && model.scanned?.name == "Made-Up Hero")
        #expect(try await library.collection().first?.name == "Made-Up Hero")
        answer = nil
        await model.scan(rival)
        #expect(held == ["Rival.bin", "Made-Up Hero.bin", "Rival.bin"] && model.scanned?.name == "Rival")
        #expect(try await library.collection().first?.name == "Rival")
    }

    @Test
    func saysWhenTheCatalogListsNothingForTheGame() async {
        let library = FakeAmiiboLibrary(source: [Self.hero, Self.rival], uses: ["0100000000001234": [Self.rival.id]])
        let unknown = AmiiboModel(title: "0100000000009999", library: library)
        #expect(!unknown.listsNoneForGame)
        await unknown.load()
        #expect(unknown.listsNoneForGame && unknown.others.count == 2 && unknown.gameName == nil)

        let known = AmiiboModel(title: "0100000000001234", library: library)
        await known.load()
        await known.generate(Self.rival)
        #expect(known.forGame.count == 1 && !known.listsNoneForGame)
        #expect(known.gameName == "Game 1234")
    }

    @Test
    func anUnreachableSourceOnlyMattersWhenThereIsNoCopy() async {
        let library = FakeAmiiboLibrary(source: [Self.hero])
        await library.setOffline(true)
        let model = AmiiboModel(title: nil, library: library)
        await model.load()
        #expect(model.failure == .offline)
        await model.add(file: URL(fileURLWithPath: "/files/Own.bin"))
        #expect(model.owned.map(\.name) == ["Own"])
        await model.add(file: URL(fileURLWithPath: "/files/notes.txt"))
        #expect(model.failure == .notAmiibo)

        await library.setOffline(false)
        await model.load()
        await library.setOffline(true)
        model.failure = nil
        await model.load()
        #expect(model.failure == nil)
        #expect(model.others == [Self.hero])
    }
}
