import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct SavesScreenTests {
    let lantern = FakeSamples.lanternValley

    private func play(_ phone: FakeDevice, saving saves: [String]) async throws {
        let id = try await phone.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        for save in saves { _ = await phone.engine.session(id)?.commitSave(Data(save.utf8)) }
        await phone.engine.session(id)?.end(.exited)
        await phone.sessions.waitUntilSettled(id)
    }

    @Test func theSavesPageNamesBothCopiesAndWhereTheCloudCopyLives() async throws {
        let world = try await FakeScenario.standard()
        try await play(world.device, saving: ["one"])
        let model = SavesModel(title: lantern.title, services: TestWorld.services(on: world.device))
        await model.reload()

        let standing = try #require(model.saves.first?.standing)
        guard case .available = standing.cloud else {
            Issue.record("the fake cloud is signed in")
            return
        }
        #expect(standing.folder != nil && model.saves.map(\.part) == [.player(.primary)])
        #expect(standing.local?.digest == FakeDigest.of("one"))
        #expect(standing.cloudCopy?.digest == FakeDigest.of("one"))
        guard case .ready = standing.check else {
            Issue.record("one line of play needs no question")
            return
        }
        #expect(model.saves.allSatisfy { !$0.isLoading } && model.failure == nil)
    }

    @Test func aGameThatKeepsTwoSavesShowsBoth() async throws {
        let world = try await FakeScenario.standard()
        let phone = world.device
        await phone.engine.setSaveKinds([.player, .device], of: lantern.title)
        await phone.engine.setLocalSave(Data("the house".utf8), of: lantern.title, part: .device)
        try await play(phone, saving: ["one"])
        let model = SavesModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.reload()
        #expect(model.saves.map(\.part) == [.player(.primary), .device])
        #expect(model.saves.map { $0.standing?.local?.digest } == [FakeDigest.of("one"), FakeDigest.of("the house")])
        #expect(model.saves.map(\.backups.count) == [1, 0])
    }

    @Test func bothSavesShowAsLoadingUntilICloudHasBroughtThemDown() async throws {
        let world = try await FakeScenario.standard()
        let phone = world.device
        await phone.engine.setSaveKinds([.player, .device], of: lantern.title)
        await phone.engine.setLocalSave(Data("the house".utf8), of: lantern.title, part: .device)
        try await play(phone, saving: ["one"])
        await world.cloud.holdDownloads(true)
        let model = SavesModel(title: lantern.title, services: TestWorld.services(on: phone))
        #expect(model.saves.map(\.isLoading) == [true])

        let loading = Task { await model.reload() }
        while await !world.cloud.isDownloadHeld { await Task.yield() }
        #expect(model.saves.map(\.part) == [.player(.primary), .device])
        #expect(model.saves.map(\.isLoading) == [true, true])
        await world.cloud.holdDownloads(false)
        await loading.value
        #expect(model.saves.map(\.isLoading) == [false, false])
        #expect(model.saves.allSatisfy { $0.standing != nil } && model.failure == nil)

        await world.cloud.holdDownloads(true)
        let again = Task { await model.reload() }
        while await !world.cloud.isDownloadHeld { await Task.yield() }
        #expect(model.saves.map { $0.standing?.local?.digest } == [FakeDigest.of("one"), FakeDigest.of("the house")])
        again.cancel()
        await world.cloud.holdDownloads(false)
        await again.value
        #expect(model.saves.map { $0.standing?.local?.digest } == [FakeDigest.of("one"), FakeDigest.of("the house")])
        #expect(model.failure == nil)
    }

    @Test func aForkShowsTheQuestionALaunchWouldAskAndChangesNothing() async throws {
        let world = try await FakeScenario.standard()
        let phone = world.device
        try await play(phone, saving: ["one"])
        let lineage = try await world.cloud.lineage(of: lantern.title, owner: .person(FakeScenario.player), as: .player(.primary))
        let base = try #require(lineage.heads.first)
        let other = SaveLineageEntry(id: "elsewhere", title: lantern.title, part: .player(.primary), digest: FakeDigest.of("theirs"), parents: base.parents, device: "elsewhere", gameBuild: nil, at: Date(), origin: .played)
        try await world.cloud.append(other, owner: .person(FakeScenario.player), by: other.device)
        await world.cloud.serverKeeps(Data("theirs".utf8), version: SaveVersion(digest: FakeDigest.of("theirs"), modified: Date(), device: "elsewhere"), of: lantern.title, owner: .person(FakeScenario.player))

        let model = SavesModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.reload()
        guard case .ask(.fork(let heads, _)) = model.saves.first?.standing?.check else {
            Issue.record("two lines of play are a fork")
            return
        }
        #expect(heads.count == 2)
        #expect(model.saves.first?.standing?.cloudCopy?.digest == FakeDigest.of("theirs"))
        #expect(model.saves.first?.standing?.local?.digest == FakeDigest.of("one"))
        #expect(try await world.cloud.lineage(of: lantern.title, owner: .person(FakeScenario.player), as: .player(.primary)).heads.count == 2)
    }

    @Test func backupsListNewestFirstAndRestoringOneKeepsWhatItReplaced() async throws {
        let world = try await FakeScenario.standard()
        let phone = world.device
        try await play(phone, saving: ["one", "two"])
        let model = SavesModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.reload()
        #expect(model.saves.first?.backups.map(\.digest) == [FakeDigest.of("two"), FakeDigest.of("one")])

        let older = try #require(model.saves.first?.backups.last)
        await model.restore(older)
        #expect(model.failure == nil)
        #expect(await phone.engine.localSaveData(of: lantern.title) == Data("one".utf8))
        #expect(model.saves.first?.standing?.local?.digest == FakeDigest.of("one"))
        #expect(model.saves.first?.backups.contains { $0.digest == FakeDigest.of("two") } == true)
    }

    @Test func deletingABackupTakesItOffThePage() async throws {
        let world = try await FakeScenario.standard()
        let phone = world.device
        try await play(phone, saving: ["one", "two"])
        let model = SavesModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.reload()
        let older = try #require(model.saves.first?.backups.last)
        await model.delete(older)
        #expect(model.failure == nil)
        #expect(model.saves.first?.backups.map(\.digest) == [FakeDigest.of("two")])
        #expect(await phone.engine.localSaveData(of: lantern.title) == Data("two".utf8))
    }

    @Test func restoringIsRefusedWhileTheGameRuns() async throws {
        let world = try await FakeScenario.standard()
        let phone = world.device
        try await play(phone, saving: ["one", "two"])
        let model = SavesModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.reload()
        let id = try await phone.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        await model.restore(try #require(model.saves.first?.backups.last))
        #expect(model.failure?.code == Reason.busy.code)
        await phone.engine.session(id)?.end(.exited)
        await phone.sessions.waitUntilSettled(id)
    }
}
