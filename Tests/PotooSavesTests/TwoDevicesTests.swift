import Foundation
import GRDB
import PotooFakes
import PotooInterface
import PotooPlay
import Testing
@testable import PotooSaves

private let game = FakeSamples.lanternValley

private actor RecordedDecisions: LaunchDecisions {
    private(set) var questions: [SaveQuestion] = []
    private let choice: SaveChoice

    init(choosing choice: SaveChoice) {
        self.choice = choice
    }

    func answer(_ question: SaveQuestion) async -> SaveChoice? {
        questions.append(question)
        return choice
    }

    func proceed(despite warning: Reason) async -> Bool { true }
}

private struct Station {
    let fake: FakeDevice
    let saves: SavesModule
    let sessions: PlaySessionsModule

    init(_ fake: FakeDevice, cloud: FakeSaveCloud) throws {
        self.fake = fake
        let engine = fake.engine
        saves = try SavesModule(database: try DatabaseQueue(), device: fake.info.id, cloud: cloud, runtime: { _ in engine }, storage: fake.storage, settings: fake.settings)
        sessions = try PlaySessionsModule(database: try DatabaseQueue(), device: fake.info, parts: PlaySessionsModule.Parts(
            library: fake.library, installer: fake.installer, saves: saves, settings: fake.settings,
            overlays: fake.workshop, engines: fake.engines, rooms: fake.rooms
        ))
    }

    @discardableResult
    func play(_ decisions: any LaunchDecisions = RecordedDecisions(choosing: .local), saving data: String? = nil) async throws -> SaveCommit? {
        let id = try await sessions.start(LaunchRequest(title: game.title), decisions: decisions)
        let session = try #require(await fake.engine.session(id))
        await session.becomePlayable()
        var commit: SaveCommit?
        if let data { commit = await session.commitSave(Data(data.utf8)) }
        await session.end(.exited)
        await sessions.waitUntilSettled(id)
        return commit
    }
}

@Suite struct TwoDevicesTests {
    @Test func savesChangedOnTwoDevicesOutOfTouchAreChosenAndTheOtherComesBack() async throws {
        let scenario = try await FakeScenario.standard()
        let cloud = scenario.cloud
        let macFake = try await FakeDevice.make(world: scenario.world, person: FakeScenario.player, deviceClass: .mac, cloud: cloud, hosts: [scenario.host])
        try await macFake.installer.prepare(game.title, on: nil)
        await macFake.installer.waitUntilIdle(game.title)
        let phone = try Station(scenario.device, cloud: cloud)
        let mac = try Station(macFake, cloud: cloud)

        try await phone.play(saving: "first launch")
        try await phone.play(saving: "harvest 1")
        try await mac.play()
        #expect(await mac.fake.engine.localSaveData(of: game.title) == Data("harvest 1".utf8))

        await cloud.setStatus(.unavailable(.offline))
        let b1 = try #require(try await mac.play(RecordedDecisions(choosing: .offline), saving: "mac harvest 2"))
        let a1 = try #require(try await phone.play(RecordedDecisions(choosing: .offline), saving: "phone harvest 2"))
        await cloud.setStatus(.available(account: "fake-account"))
        _ = try await mac.saves.check(game.title, slot: .primary, expected: nil)
        await cloud.serverKeeps(Data("mac harvest 2".utf8), version: SaveVersion(digest: b1.digest, modified: b1.at, device: mac.fake.info.id), of: game.title)

        let asked = RecordedDecisions(choosing: .local)
        try await phone.play(asked, saving: "phone harvest 3")
        let questions = await asked.questions
        #expect(questions.count == 1)
        guard case .fork(let heads, let local?, let other?) = questions.first else {
            Issue.record("the phone started without asking: \(questions)")
            return
        }
        #expect(local.digest == a1.digest)
        #expect(other.digest == b1.digest)
        #expect(Set(heads.map(\.digest)) == [a1.digest, b1.digest])

        let kept = await phone.saves.snapshots(of: game.title, slot: .primary).first { $0.digest == b1.digest }
        let macSave = try #require(kept)
        try await phone.saves.restore(macSave)
        #expect(await phone.fake.engine.localSaveData(of: game.title) == Data("mac harvest 2".utf8))
        let lineage = try await phone.saves.lineage(of: game.title, slot: .primary)
        #expect(lineage.heads.count == 1)
        #expect(lineage.heads.first?.digest == b1.digest)
    }

    @Test func onceChosenTheOtherDeviceFollowsWithoutAsking() async throws {
        let scenario = try await FakeScenario.standard()
        let cloud = scenario.cloud
        let macFake = try await FakeDevice.make(world: scenario.world, person: FakeScenario.player, deviceClass: .mac, cloud: cloud, hosts: [scenario.host])
        try await macFake.installer.prepare(game.title, on: nil)
        await macFake.installer.waitUntilIdle(game.title)
        let phone = try Station(scenario.device, cloud: cloud)
        let mac = try Station(macFake, cloud: cloud)

        try await phone.play(saving: "first launch")
        try await phone.play(saving: "harvest 1")
        try await mac.play()
        await cloud.setStatus(.unavailable(.offline))
        let b1 = try #require(try await mac.play(RecordedDecisions(choosing: .offline), saving: "mac harvest 2"))
        try await phone.play(RecordedDecisions(choosing: .offline), saving: "phone harvest 2")
        await cloud.setStatus(.available(account: "fake-account"))
        _ = try await mac.saves.check(game.title, slot: .primary, expected: nil)
        await cloud.serverKeeps(Data("mac harvest 2".utf8), version: SaveVersion(digest: b1.digest, modified: b1.at, device: mac.fake.info.id), of: game.title)
        try await phone.play(RecordedDecisions(choosing: .local), saving: "phone harvest 3")

        let followed = RecordedDecisions(choosing: .local)
        try await mac.play(followed)
        #expect(await followed.questions.isEmpty)
        #expect(await mac.fake.engine.localSaveData(of: game.title) == Data("phone harvest 3".utf8))
        #expect(await mac.saves.snapshots(of: game.title, slot: .primary).contains { $0.digest == b1.digest })
    }
}
