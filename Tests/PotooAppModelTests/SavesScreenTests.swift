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

        let standing = try #require(model.standing)
        guard case .available = standing.cloud else {
            Issue.record("the fake cloud is signed in")
            return
        }
        #expect(standing.folder != nil && model.folder == standing.folder)
        #expect(standing.local?.digest == FakeDigest.of("one"))
        #expect(standing.cloudCopy?.digest == FakeDigest.of("one"))
        guard case .ready = standing.check else {
            Issue.record("one line of play needs no question")
            return
        }
        #expect(model.isLoaded && model.failure == nil)
    }

    @Test func aForkShowsTheQuestionALaunchWouldAskAndChangesNothing() async throws {
        let world = try await FakeScenario.standard()
        let phone = world.device
        try await play(phone, saving: ["one"])
        let lineage = try await world.cloud.lineage(of: lantern.title, slot: .primary)
        let base = try #require(lineage.heads.first)
        let other = SaveLineageEntry(id: "elsewhere", title: lantern.title, slot: .primary, digest: FakeDigest.of("theirs"), parents: base.parents, device: "elsewhere", gameBuild: nil, at: Date(), origin: .played)
        try await world.cloud.append(other)
        await world.cloud.serverKeeps(Data("theirs".utf8), version: SaveVersion(digest: FakeDigest.of("theirs"), modified: Date(), device: "elsewhere"), of: lantern.title)

        let model = SavesModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.reload()
        guard case .ask(.fork(let heads, _, _)) = model.standing?.check else {
            Issue.record("two lines of play are a fork")
            return
        }
        #expect(heads.count == 2)
        #expect(model.standing?.cloudCopy?.digest == FakeDigest.of("theirs"))
        #expect(model.standing?.local?.digest == FakeDigest.of("one"))
        #expect(try await world.cloud.lineage(of: lantern.title, slot: .primary).heads.count == 2)
    }

    @Test func backupsListNewestFirstAndRestoringOneKeepsWhatItReplaced() async throws {
        let world = try await FakeScenario.standard()
        let phone = world.device
        try await play(phone, saving: ["one", "two"])
        let model = SavesModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.reload()
        #expect(model.backups.map(\.digest) == [FakeDigest.of("two"), FakeDigest.of("one")])

        let older = try #require(model.backups.last)
        await model.restore(older)
        #expect(model.failure == nil)
        #expect(await phone.engine.localSaveData(of: lantern.title) == Data("one".utf8))
        #expect(model.standing?.local?.digest == FakeDigest.of("one"))
        #expect(model.backups.contains { $0.digest == FakeDigest.of("two") })
    }

    @Test func restoringIsRefusedWhileTheGameRuns() async throws {
        let world = try await FakeScenario.standard()
        let phone = world.device
        try await play(phone, saving: ["one", "two"])
        let model = SavesModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.reload()
        let id = try await phone.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        await model.restore(try #require(model.backups.last))
        #expect(model.failure?.code == Reason.busy.code)
        await phone.engine.session(id)?.end(.exited)
        await phone.sessions.waitUntilSettled(id)
    }
}
