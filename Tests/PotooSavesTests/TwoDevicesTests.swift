import Foundation
import GRDB
import PotooFakes
import PotooInterface
import PotooPlay
import Testing
@testable import PotooSaves

@Suite struct TwoDevicesTests {
    @Test(.timeLimit(.minutes(1))) func aSaveReachingTheCloudIsAChangeOfItsOwn() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        var changes = phone.saves.changes().makeAsyncIterator()
        await scenario.cloud.serverKeeps(Data("sent".utf8), version: SaveVersion(digest: Digest("sent"), modified: Date(), device: phone.fake.info.id), of: game.title, owner: .person(FakeScenario.player))
        #expect(await changes.next() == .changed(game.title))
    }

    @Test func savesChangedOnTwoDevicesOutOfTouchAreChosenAndTheOtherComesBack() async throws {
        let scenario = try await FakeScenario.standard()
        let cloud = scenario.cloud
        let phone = try Station(scenario.device, cloud: cloud)
        let mac = try await Station.mac(beside: scenario)

        try await phone.play(saving: "first launch")
        try await phone.play(saving: "harvest 1")
        try await mac.play()
        #expect(await mac.fake.engine.localSaveData(of: game.title) == Data("harvest 1".utf8))

        await cloud.setStatus(.unavailable(.offline))
        let b1 = try #require(try await mac.play(RecordedDecisions(choosing: .offline), saving: "mac harvest 2"))
        let a1 = try #require(try await phone.play(RecordedDecisions(choosing: .offline), saving: "phone harvest 2"))
        await cloud.setStatus(.available(account: "fake-account"))
        _ = try await mac.saves.check(game.title, part: .player(.primary), expected: nil)
        await cloud.serverKeeps(Data("mac harvest 2".utf8), version: SaveVersion(digest: b1.digest, modified: b1.at, device: mac.fake.info.id), of: game.title, owner: .person(FakeScenario.player))

        let asked = RecordedDecisions(choosing: .local)
        try await phone.play(asked, saving: "phone harvest 3")
        let questions = await asked.questions
        #expect(questions.count == 1)
        guard case .fork(let heads, let offers) = questions.first else {
            Issue.record("the phone started without asking: \(questions)")
            return
        }
        #expect(offers.map(\.copy.digest) == [b1.digest, a1.digest])
        #expect(Set(heads.map(\.digest)) == [a1.digest, b1.digest])

        let kept = try await phone.saves.snapshots(of: game.title, part: .player(.primary)).first { $0.digest == b1.digest }
        let macSave = try #require(kept)
        try await phone.saves.restore(macSave)
        #expect(await phone.fake.engine.localSaveData(of: game.title) == Data("mac harvest 2".utf8))
        let lineage = try await phone.saves.lineage(of: game.title, part: .player(.primary))
        #expect(lineage.heads.count == 1)
        #expect(lineage.heads.first?.digest == b1.digest)
    }

    @Test func aRestoreIsNotUndoneByWhatAnotherDeviceTookBeforeItsHistoryArrived() async throws {
        let scenario = try await FakeScenario.standard(), cloud = scenario.cloud
        let phone = try Station(scenario.device, cloud: cloud), mac = try await Station.mac(beside: scenario)
        await cloud.holdLineage(of: phone.fake.info.id, true)
        try await phone.play(saving: "harvest 1")
        try await mac.play(RecordedDecisions(choosing: .cloud), saving: "mac harvest 2")
        await cloud.setStatus(.unavailable(.offline))
        try await phone.play(RecordedDecisions(choosing: .offline), saving: "phone harvest 2")
        let first = try #require(try await phone.snapshots().first { $0.digest == FakeDigest.of("harvest 1") })
        try await phone.saves.restore(first)
        await cloud.setStatus(.available(account: "fake-account"))
        await cloud.holdLineage(of: phone.fake.info.id, false)

        guard case .ask(.fork(_, let offers)) = try await phone.saves.check(game.title, part: .player(.primary), expected: nil) else {
            Issue.record("the restored save and the Mac's are two lines of play")
            return
        }
        #expect(offers.map(\.copy.digest) == ["mac harvest 2", "harvest 1"].map { FakeDigest.of($0) })
        #expect(offers.map(\.isOlder) == [false, false])
    }

    @Test func onceChosenTheOtherDeviceFollowsWithoutAsking() async throws {
        let scenario = try await FakeScenario.standard()
        let cloud = scenario.cloud
        let phone = try Station(scenario.device, cloud: cloud)
        let mac = try await Station.mac(beside: scenario)

        try await phone.play(saving: "first launch")
        try await phone.play(saving: "harvest 1")
        try await mac.play()
        await cloud.setStatus(.unavailable(.offline))
        let b1 = try #require(try await mac.play(RecordedDecisions(choosing: .offline), saving: "mac harvest 2"))
        try await phone.play(RecordedDecisions(choosing: .offline), saving: "phone harvest 2")
        await cloud.setStatus(.available(account: "fake-account"))
        _ = try await mac.saves.check(game.title, part: .player(.primary), expected: nil)
        await cloud.serverKeeps(Data("mac harvest 2".utf8), version: SaveVersion(digest: b1.digest, modified: b1.at, device: mac.fake.info.id), of: game.title, owner: .person(FakeScenario.player))
        try await phone.play(RecordedDecisions(choosing: .local), saving: "phone harvest 3")

        let followed = RecordedDecisions(choosing: .local)
        try await mac.play(followed)
        #expect(await followed.questions.isEmpty)
        #expect(await mac.fake.engine.localSaveData(of: game.title) == Data("phone harvest 3".utf8))
        #expect(try await mac.saves.snapshots(of: game.title, part: .player(.primary)).contains { $0.digest == b1.digest })
    }
}
