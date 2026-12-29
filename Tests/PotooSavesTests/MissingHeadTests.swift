import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooSaves

@Suite struct MissingHeadTests {
    private struct Apart {
        let cloud: FakeSaveCloud
        let phone: Station
        let mac: Station
        let away: SaveCommit

        init() async throws {
            let scenario = try await FakeScenario.standard()
            cloud = scenario.cloud
            phone = try Station(scenario.device, cloud: cloud)
            mac = try await Station.mac(beside: scenario)
            try await phone.play(saving: "harvest 1")
            try await mac.play()
            await cloud.setStatus(.unavailable(.offline))
            away = try #require(try await mac.play(RecordedDecisions(choosing: .offline), saving: "mac harvest 2"))
            try await phone.play(RecordedDecisions(choosing: .offline), saving: "phone harvest 2")
            await cloud.setStatus(.available(account: "fake-account"))
            _ = try await mac.saves.check(game.title, part: .player(.primary), expected: nil)
        }

        func theMacsSaveArrives() async {
            await cloud.serverKeeps(Data("mac harvest 2".utf8), version: SaveVersion(digest: away.digest, modified: away.at, device: mac.fake.info.id), of: game.title, owner: .person(FakeScenario.player))
        }
    }

    @Test func aSaveThatHasNotArrivedIsNotSettledByAnAnswer() async throws {
        let apart = try await Apart()
        try await apart.phone.play(RecordedDecisions(choosing: .local), saving: "phone harvest 3")
        #expect(try await apart.phone.lineage().heads.contains { $0.digest == apart.away.digest })

        await apart.theMacsSaveArrives()
        let asked = RecordedDecisions(choosing: .cloud)
        try await apart.phone.play(asked)
        #expect(await asked.questions.count == 1)
        #expect(await apart.phone.fake.engine.localSaveData(of: game.title) == Data("mac harvest 2".utf8))
        #expect(try await apart.phone.lineage().heads.map(\.digest) == [apart.away.digest])
    }

    @Test func theOlderCopyInTheCloudIsNotOfferedInItsPlace() async throws {
        let apart = try await Apart()
        guard case .ask(let question) = try await apart.phone.saves.check(game.title, part: .player(.primary), expected: nil) else {
            Issue.record("two lines of play must be asked about")
            return
        }
        guard case .fork(_, let local, let cloud, _) = question else {
            Issue.record("the phone's own line can go on: \(question)")
            return
        }
        #expect(local?.digest == FakeDigest.of("phone harvest 2"))
        #expect(cloud == nil)
    }

    @Test func aMissingSaveIsAskedAboutOnceUntilItArrives() async throws {
        let apart = try await Apart()
        try await apart.phone.play(RecordedDecisions(choosing: .local), saving: "phone harvest 3")
        let again = RecordedDecisions(choosing: .local)
        try await apart.phone.play(again, saving: "phone harvest 4")
        #expect(await again.questions.isEmpty)
        #expect(await apart.cloud.stored(game.title, owner: .person(FakeScenario.player))?.data == Data("phone harvest 4".utf8))
    }
}
