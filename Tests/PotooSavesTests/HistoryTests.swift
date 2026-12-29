import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooSaves

@Suite struct HistoryTests {
    @Test func aDeviceWithoutASaveAsksWhenTheCloudIsBehindTheHistory() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let mac = try await Station.mac(beside: scenario)
        try await phone.play(saving: "first launch")
        let a = try #require(try await phone.play(saving: "harvest A"))
        let b = try #require(try await phone.play(saving: "harvest B"))
        await scenario.cloud.serverKeeps(Data("harvest A".utf8), version: SaveVersion(digest: a.digest, modified: a.at, device: phone.fake.info.id), of: game.title, owner: .person(FakeScenario.player))

        let asked = RecordedDecisions(choosing: nil)
        await #expect(throws: Reason.cancelled) {
            try await mac.play(asked)
        }
        let questions = await asked.questions
        #expect(questions.count == 1)
        guard case .cloudBehind(let newest, let offers) = questions.first else {
            Issue.record("the Mac started without asking: \(questions)")
            return
        }
        #expect(newest?.digest == b.digest)
        #expect(newest?.device == phone.fake.info.id)
        #expect(offers.map(\.copy.digest) == [a.digest])
        #expect(offers.map(\.choice) == [.cloud])
        #expect(await mac.fake.engine.localSaveData(of: game.title) == nil)
    }

    @Test func aSaveWhoseHistoryArrivesLateJoinsThatHistoryAsOneLine() async throws {
        let scenario = try await FakeScenario.standard()
        let cloud = scenario.cloud
        let phone = try Station(scenario.device, cloud: cloud)
        let oldApp: DeviceRef = "old-app"
        let converted = Data("carried over".utf8)
        let digest = FakeDigest.of(converted)
        await cloud.serverKeeps(converted, version: SaveVersion(digest: digest, modified: Date(timeIntervalSince1970: 1_790_000_000), device: oldApp), of: game.title, owner: .person(FakeScenario.player))
        await cloud.holdLineage(of: oldApp, true)
        try await cloud.append(SaveLineageEntry(title: game.title, part: .player(.primary), digest: digest, parents: [], device: oldApp, gameBuild: nil, at: Date(timeIntervalSince1970: 1_790_000_000), origin: .converted), owner: .person(FakeScenario.player), by: oldApp)

        let asked = RecordedDecisions(choosing: .cloud)
        let child = try #require(try await phone.play(asked, saving: "after the move"))
        #expect(await asked.questions.count == 1)
        #expect(try await phone.lineage().heads.count == 1)

        await cloud.holdLineage(of: oldApp, false)
        let after = try await phone.lineage()
        let head = try #require(after.heads.first)
        #expect(after.heads.count == 1)
        #expect(head.digest == child.digest)
        #expect(after.isOnPath(digest, to: head))
    }

    @Test func oneGamesHistoryTheCloudRefusesHoldsBackNoOther() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let other: TitleID = "0100AAAA00010000", commit = SaveCommit(part: .player(.primary), number: 1, digest: "sha256:other", at: Date())
        try await phone.deviceDatabase.write { db in
            for (id, title) in [("refused", game.title), ("sent", other)] {
                try SaveRows(of: phone.player.person).insert(SaveLineageEntry(id: id, title: title, part: .player(.primary), digest: commit.digest, parents: [], device: phone.fake.info.id, gameBuild: nil, at: commit.at, origin: .played), in: db)
            }
        }
        await scenario.cloud.refuseHistory(of: game.title, true)
        await phone.saves.appendWaiting()
        #expect(try await phone.deviceDatabase.read { db in try SaveRows(of: phone.player.person).unappended(for: [:], in: db) }.map(\.id) == ["refused"])
        await scenario.cloud.refuseHistory(of: game.title, false)
        await phone.saves.appendWaiting()
        #expect(try await phone.deviceDatabase.read { db in try SaveRows(of: phone.player.person).unappended(for: [:], in: db) }.isEmpty)
    }
}
