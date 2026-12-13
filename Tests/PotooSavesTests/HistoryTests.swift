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
        await scenario.cloud.serverKeeps(Data("harvest A".utf8), version: SaveVersion(digest: a.digest, modified: a.at, device: phone.fake.info.id), of: game.title)

        let asked = RecordedDecisions(choosing: nil)
        await #expect(throws: Reason.cancelled) {
            try await mac.play(asked)
        }
        let questions = await asked.questions
        #expect(questions.count == 1)
        guard case .cloudBehind(let expected, let cloud) = questions.first else {
            Issue.record("the Mac started without asking: \(questions)")
            return
        }
        #expect(expected == b.digest)
        #expect(cloud?.digest == a.digest)
        #expect(await mac.fake.engine.localSaveData(of: game.title) == nil)
    }

    @Test(arguments: [false, true])
    func aSaveWhoseHistoryArrivesLateGetsItsCreditFromThatHistory(convertedClean: Bool) async throws {
        let scenario = try await FakeScenario.standard()
        let cloud = scenario.cloud
        let phone = try Station(scenario.device, cloud: cloud)
        let oldApp: DeviceID = "old-app"
        let converted = Data("carried over".utf8)
        let digest = FakeDigest.of(converted)
        await cloud.serverKeeps(converted, version: SaveVersion(digest: digest, modified: Date(timeIntervalSince1970: 1_790_000_000), device: oldApp), of: game.title)
        await cloud.holdLineage(of: oldApp, true)
        try await cloud.append(SaveLineageEntry(title: game.title, slot: .primary, digest: digest, parents: [], device: oldApp, gameBuild: nil, at: Date(timeIntervalSince1970: 1_790_000_000), origin: .converted, clean: convertedClean))

        let asked = RecordedDecisions(choosing: .cloud)
        let child = try #require(try await phone.play(asked, saving: "after the move"))
        #expect(await asked.questions.count == 1)
        let before = try await phone.lineage()
        #expect(try before.heads.count == 1 && !before.isClean(#require(before.heads.first)))

        await cloud.holdLineage(of: oldApp, false)
        let after = try await phone.lineage()
        let head = try #require(after.heads.first)
        #expect(after.heads.count == 1)
        #expect(head.digest == child.digest)
        #expect(after.isOnPath(digest, to: head))
        #expect(after.isClean(head) == convertedClean)
        #expect(await phone.snapshots().first { $0.digest == child.digest }?.clean == convertedClean)
    }
}
