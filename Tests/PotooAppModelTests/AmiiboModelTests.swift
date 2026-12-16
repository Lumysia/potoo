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
    func listsAGamesFiguresFirstAndMovesAnAddedOneToTheCollection() async {
        let library = FakeAmiiboLibrary(source: [Self.hero, Self.rival], uses: ["0100000000001234": [Self.rival.id]])
        let model = AmiiboModel(title: "0100000000001234", library: library)
        await model.load()
        #expect(model.forGame == [Self.rival])
        #expect(model.others == [Self.hero])
        #expect(model.owned.isEmpty)

        let added = await model.add(Self.rival)
        #expect(added?.figure == Self.rival)
        #expect(model.owned.map(\.name) == ["Rival"])
        #expect(model.forGame.isEmpty)

        model.search = "series"
        #expect(model.owned.map(\.name) == ["Rival"])
        #expect(model.others == [Self.hero])
        model.search = "made-up"
        #expect(model.owned.isEmpty)
        #expect(model.others == [Self.hero])
    }

    @Test
    func generatesEveryFigureOfTheGameTheCollectionLacks() async {
        let third = AmiiboFigure(id: "0555000000010002", name: "Third", series: "Other Series")
        let library = FakeAmiiboLibrary(source: [Self.hero, Self.rival, third], uses: ["0100000000001234": [Self.rival.id, third.id]])
        let model = AmiiboModel(title: "0100000000001234", library: library)
        await model.load()
        _ = await model.add(Self.rival)
        model.search = "nothing matches"
        await model.generateAllForGame()
        #expect(model.generated == 1)
        #expect(model.generating == nil)
        model.search = ""
        #expect(Set(model.owned.map(\.name)) == ["Rival", "Third"])
        #expect(model.forGame.isEmpty && model.others == [Self.hero])
        await model.generateAllForGame()
        #expect(model.generated == 1)
    }

    @Test
    func pickingAGameNarrowsTheCatalogToItsFigures() async {
        let library = FakeAmiiboLibrary(source: [Self.hero, Self.rival], uses: ["0100000000001234": [Self.rival.id], "0100000000005678": [Self.hero.id]])
        let model = AmiiboModel(title: nil, library: library)
        await model.load()
        #expect(model.games.others.map(\.id) == ["0100000000001234", "0100000000005678"])
        #expect(model.forGame.isEmpty && model.others.count == 2)
        await model.pick("0100000000001234")
        #expect(model.forGame == [Self.rival] && model.others.isEmpty)
        await model.generateAllForGame()
        #expect(model.generated == 1 && model.owned.map(\.name) == ["Rival"])
        await model.pick(nil)
        #expect(model.others == [Self.hero])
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
        _ = await known.add(Self.rival)
        #expect(known.forGame.isEmpty && !known.listsNoneForGame)
        #expect(known.gameName == "Game 1234")
    }

    @Test
    func anUnreachableSourceOnlyMattersWhenThereIsNoCopy() async {
        let library = FakeAmiiboLibrary(source: [Self.hero])
        await library.setOffline(true)
        let model = AmiiboModel(title: nil, library: library)
        await model.load()
        #expect(model.failure == .offline)
        #expect(await model.add(file: URL(fileURLWithPath: "/files/Own.bin"))?.name == "Own")
        #expect(await model.add(file: URL(fileURLWithPath: "/files/notes.txt")) == nil)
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
