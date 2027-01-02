import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct SaveImportTests {
    let lantern = FakeSamples.lanternValley
    let ren = Player(id: "player-2", name: "Ren", avatar: PlayerAvatar(animal: "fox", color: "green"), slot: UserSlot(rawValue: 2)!, added: Date(timeIntervalSince1970: 0))

    private func drop(_ text: String, as name: String, in model: SaveImportModel) throws {
        let item = model.folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: item.appendingPathComponent("save"))
    }

    private func items(in model: SaveImportModel, _ folder: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: model.folder.appendingPathComponent(folder).path)) ?? []
    }

    @Test func aSaveNamingItsGameGoesInForTheOnlyPlayerWithoutAQuestion() async throws {
        let world = try await FakeScenario.standard()
        let model = SaveImportModel(services: TestWorld.services(on: world.device))
        try drop("a harvest from elsewhere", as: lantern.title.rawValue, in: model)

        await model.pickUp()

        #expect(model.question == nil)
        #expect(model.outcomes == [.imported(game: lantern.name.resolved(), player: TestWorld.player.name)])
        #expect(await world.device.engine.localSaveData(of: lantern.title) == Data("a harvest from elsewhere".utf8))
        #expect(items(in: model, SaveImportModel.doneFolder) == [lantern.title.rawValue])
        #expect(items(in: model, "").sorted() == [SaveImportModel.doneFolder])
    }

    @Test func filesThatNameNeitherGameNorPlayerAskOnceAndTheSameSaveTwiceChangesNothing() async throws {
        let world = try await FakeScenario.standard()
        let model = SaveImportModel(services: TestWorld.services(on: world.device, players: FakePlayers([TestWorld.player, ren])))
        try drop("an evening in the valley", as: "backup", in: model)

        let picking = Task { await model.pickUp() }
        let question = try await waitForQuestion(model)
        #expect(question.games.map(\.title).contains(lantern.title))
        #expect(question.players.map(\.name) == [TestWorld.player.name, ren.name])
        model.answer(SaveImportModel.Answer(title: lantern.title, player: ren))
        await picking.value

        #expect(model.outcomes == [.imported(game: lantern.name.resolved(), player: ren.name)])
        #expect(await world.device.engine.localSaveData(of: lantern.title, part: .player(ren.slot)) == Data("an evening in the valley".utf8))

        model.clearOutcomes()
        let done = model.folder.appendingPathComponent(SaveImportModel.doneFolder).appendingPathComponent("backup")
        let again = Task { await model.bring([done], for: lantern.title) }
        let second = try await waitForQuestion(model)
        #expect(second.games.isEmpty)
        model.answer(SaveImportModel.Answer(player: ren))
        await again.value
        #expect(model.outcomes == [.alreadyIn(game: lantern.name.resolved(), player: ren.name)])
    }

    @Test func bareFilesAreReadAgainByTheEngineOfTheGameThePlayerNames() async throws {
        let world = try await FakeScenario.standard()
        let model = SaveImportModel(services: TestWorld.services(on: world.device))
        try drop("an evening in the valley", as: "backup", in: model)

        let picking = Task { await model.pickUp() }
        _ = try await waitForQuestion(model)
        model.answer(SaveImportModel.Answer(title: lantern.title))
        await picking.value

        #expect(await world.device.saves.searches == [nil, lantern.title])
        #expect(model.outcomes == [.imported(game: lantern.name.resolved(), player: TestWorld.player.name)])
    }

    @Test func aZipThatIsNotAllThereSaysSo() async throws {
        let world = try await FakeScenario.standard()
        let model = SaveImportModel(services: TestWorld.services(on: world.device))
        try FileManager.default.createDirectory(at: model.folder, withIntermediateDirectories: true)
        try Data([0x50, 0x4B, 0x03, 0x04, 1, 2, 3]).write(to: model.folder.appendingPathComponent("Saves.zip"))

        await model.pickUp()

        #expect(model.outcomes == [.failed(item: "Saves.zip", .archiveDamaged.with(["error": "missingEndOfCentralDirectoryRecord"]))])
        #expect(items(in: model, SaveImportModel.notImportedFolder) == ["Saves.zip"])
    }

    @Test func aFolderWithNoSaveIsSetAside() async throws {
        let world = try await FakeScenario.standard()
        let model = SaveImportModel(services: TestWorld.services(on: world.device))
        let item = model.folder.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        try Data("not a save".utf8).write(to: item.appendingPathComponent("readme.txt"))

        await model.pickUp()

        #expect(model.outcomes == [.noSave(item: "notes")])
        #expect(items(in: model, SaveImportModel.notImportedFolder) == ["notes"])
    }

    private func waitForQuestion(_ model: SaveImportModel) async throws -> SaveImportModel.Question {
        try await eventually { model.question != nil }
        return try #require(model.question)
    }
}
