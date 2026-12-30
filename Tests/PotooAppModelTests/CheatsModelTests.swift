import Foundation
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing
@testable import PotooAppModel

@MainActor
struct CheatsModelTests {
    @Test
    func showsTheInstalledBuildsCheatsAndTurnsThemOn() async throws {
        let device = try await FakeScenario.preview().device
        let installed = try #require(await device.installer.states().first { $0.current != nil })
        let build = try #require(installed.current?.artifact.gameBuild)
        let library = FakeCheatLibrary(source: [installed.title: [build: ["Full Health", "Moon Jump"]]])
        let model = CheatsModel(title: installed.title, library: library, services: TestWorld.services(on: device))

        await model.load()
        #expect(model.list?.cheats.map(\.name) == ["Full Health", "Moon Jump"])
        #expect(model.failure == nil)
        model.searchText = " moon "
        #expect(model.isSearching && model.found.map(\.name) == ["Moon Jump"])
        model.searchText = ""
        await model.turn(try #require(model.list?.cheats.last), on: true)
        #expect(model.list?.cheats.map(\.isOn) == [false, true])

        #expect(await model.save(CheatDraft(name: "Big Wallet", code: ""), replacing: nil) == Reason.cheatCodeInvalid.with(["line": "0"]))
        #expect(await model.save(CheatDraft(name: "Moon Jump", code: "04000000 00000050 0000270F"), replacing: nil) == .cheatNameTaken)
        #expect(await model.save(CheatDraft(name: "Big Wallet", code: "04000000 00000050 0000270F"), replacing: nil) == nil)
        #expect(model.list?.cheats.map(\.isOwn) == [false, false, true])
        await model.delete(try #require(model.list?.cheats.last))
        #expect(model.list?.cheats.count == 2)

        await library.setOffline(true)
        await model.load()
        #expect(model.failure == nil)
        await model.refresh()
        #expect(model.failure == .offline)
        #expect(model.list?.cheats.count == 2)
    }

    @Test
    func namesTheInstalledVersionAndTheOtherVersionsThatHaveCheats() async throws {
        let device = try await FakeScenario.preview().device
        let installed = try #require(await device.installer.states().first { $0.current != nil })
        let choice = try #require(await device.library.choice(for: installed.title))
        let offer = try #require(await device.client.catalog(of: choice.host)?.games.first { $0.title == installed.title })
        let chosen = try #require(offer.versions.first { $0.update == choice.update })
        let named = try #require(offer.versions.first { $0.display != nil })
        let library = FakeCheatLibrary(
            source: [installed.title: ["AAAAAAAAAAAAAAAA": ["Moon Jump"], "BBBBBBBBBBBBBBBB": ["Full Health"], "CCCCCCCCCCCCCCCC": ["Fly"]]],
            versions: ["AAAAAAAAAAAAAAAA": named.number, "BBBBBBBBBBBBBBBB": 9_999_999]
        )
        let model = CheatsModel(title: installed.title, library: library, services: TestWorld.services(on: device))

        await model.load()
        #expect(model.list?.cheats.isEmpty == true)
        #expect(model.installedVersion == CheatsModel.VersionName(number: chosen.number, display: chosen.display))
        #expect(model.otherVersions == [
            CheatsModel.VersionName(number: 9_999_999, build: "BBBBBBBBBBBBBBBB"),
            CheatsModel.VersionName(number: named.number, display: named.display, build: "AAAAAAAAAAAAAAAA"),
            CheatsModel.VersionName(build: "CCCCCCCCCCCCCCCC"),
        ])
    }

    @Test
    func aGameTheCollectionDoesNotListHasAnEmptyListThatTakesTheFirstCheat() async throws {
        let device = try await FakeScenario.preview().device
        let installed = try #require(await device.installer.states().first { $0.current != nil })
        let model = CheatsModel(title: installed.title, library: FakeCheatLibrary(), services: TestWorld.services(on: device))

        await model.load()
        #expect(model.list?.cheats.isEmpty == true)
        #expect(model.list?.checked != nil)
        #expect(!model.isFetching)
        #expect(model.failure == nil)

        #expect(await model.save(CheatDraft(name: "Big Wallet", code: "04000000 00000050 0000270F"), replacing: nil) == nil)
        #expect(model.list?.cheats.map(\.name) == ["Big Wallet"])
    }
}
