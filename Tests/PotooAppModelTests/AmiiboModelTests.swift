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
