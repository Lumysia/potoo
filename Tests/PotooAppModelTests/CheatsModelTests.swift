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
        let model = CheatsModel(title: installed.title, library: library, installer: device.installer)

        await model.load()
        #expect(model.list?.cheats.map(\.name) == ["Full Health", "Moon Jump"])
        #expect(model.failure == nil)
        await model.turn(try #require(model.list?.cheats.last), on: true)
        #expect(model.list?.cheats.map(\.isOn) == [false, true])

        await library.setOffline(true)
        await model.load()
        #expect(model.failure == nil)
        await model.refresh()
        #expect(model.failure == .offline)
        #expect(model.list?.cheats.count == 2)
    }
}
