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
        let model = CheatsModel(title: installed.title, library: library, installer: device.installer, sessions: device.sessions)

        await model.load()
        #expect(model.list?.cheats.map(\.name) == ["Full Health", "Moon Jump"])
        #expect(model.failure == nil)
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
    func aGameTheCollectionDoesNotListHasAnEmptyListThatTakesTheFirstCheat() async throws {
        let device = try await FakeScenario.preview().device
        let installed = try #require(await device.installer.states().first { $0.current != nil })
        let model = CheatsModel(title: installed.title, library: FakeCheatLibrary(), installer: device.installer, sessions: device.sessions)

        await model.load()
        #expect(model.list?.cheats.isEmpty == true)
        #expect(model.list?.checked != nil)
        #expect(!model.isFetching)
        #expect(model.failure == nil)

        #expect(await model.save(CheatDraft(name: "Big Wallet", code: "04000000 00000050 0000270F"), replacing: nil) == nil)
        #expect(model.list?.cheats.map(\.name) == ["Big Wallet"])
    }
}
