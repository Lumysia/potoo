import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SavesExportTests {
    let lantern = FakeSamples.lanternValley

    private func imported(_ text: String, on world: FakeScenario) async throws -> AppModel {
        let app = AppModel(services: TestWorld.services(on: world.device))
        let item = app.saveImport.folder.appendingPathComponent(lantern.title.rawValue, isDirectory: true)
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: item.appendingPathComponent("save"))
        await app.saveImport.pickUp()
        app.saveImport.clearOutcomes()
        return app
    }

    @Test(arguments: [false, true])
    func anExportedFileGoesInOnAnotherDevice(_ isEverything: Bool) async throws {
        let app = try await imported("a harvest", on: try await FakeScenario.standard())
        #expect(await app.hasSaves())
        let file = try await app.export(isEverything ? .everything : .game(lantern.title), name: "Lantern: Valley").write()
        #expect(file.lastPathComponent == "Lantern  Valley.zip")

        let other = try await FakeScenario.standard()
        let there = AppModel(services: TestWorld.services(on: other.device))
        await there.saveImport.bring([file])

        #expect(there.saveImport.outcomes == [.imported(game: lantern.name.resolved(), player: TestWorld.player.name)])
        #expect(await other.device.engine.localSaveData(of: lantern.title) == Data("a harvest".utf8))
    }

    @Test func aBackupGoesOutAsItWas() async throws {
        let world = try await FakeScenario.standard()
        let app = try await imported("a harvest", on: world)
        let backup = try #require(try await app.services.saves.snapshots(of: lantern.title, part: .player(.primary)).last)
        let file = try await app.export(.backup(backup), name: "Backup").write()

        let other = try await FakeScenario.standard()
        let there = AppModel(services: TestWorld.services(on: other.device))
        await there.saveImport.bring([file])
        #expect(await other.device.engine.localSaveData(of: lantern.title) == Data("a harvest".utf8))
    }

    @Test func withoutASaveThereIsNothingToExport() async throws {
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.standard().device))
        let refused = await #expect(throws: Reason.self) { try await app.export(.game(lantern.title), name: "None").write() }
        #expect(refused?.code == Reason.notFound.code)
    }
}
