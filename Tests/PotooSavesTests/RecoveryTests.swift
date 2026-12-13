import Foundation
import PotooFakes
import PotooInterface
import PotooPlay
import Testing
@testable import PotooSaves

@Suite struct RecoveryTests {
    @Test func aSaveThatCouldNotBeRecordedIsRetriedFromTheSessionEvidence() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        try await phone.play(saving: "first launch")
        try await phone.play(saving: "harvest A")
        await scenario.cloud.setStatus(.unavailable(.offline))
        try await phone.failLineageWrites(true)
        let b = try #require(try await phone.play(RecordedDecisions(choosing: .offline), saving: "harvest B"))
        try await phone.failLineageWrites(false)
        #expect(await phone.fake.engine.unsettledSessions().count == 1)

        await phone.sessions.settleUnfinished()
        #expect(try await phone.lineage().heads.map(\.digest) == [b.digest])
        #expect(await phone.snapshots().contains { $0.digest == b.digest })
        #expect(await phone.fake.engine.unsettledSessions().isEmpty)
    }

    @Test func aLaunchWaitsForTheSavesAnEarlierSessionCouldNotRecord() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        try await phone.play(saving: "first launch")
        await scenario.cloud.setStatus(.unavailable(.offline))
        try await phone.failLineageWrites(true)
        try await phone.play(RecordedDecisions(choosing: .offline), saving: "harvest B")
        await #expect(throws: Reason.self) {
            try await phone.play(RecordedDecisions(choosing: .offline), saving: "harvest C")
        }
        try await phone.failLineageWrites(false)
        let c = try #require(try await phone.play(RecordedDecisions(choosing: .offline), saving: "harvest C"))
        let lineage = try await phone.lineage()
        let head = try #require(lineage.heads.first)
        #expect(lineage.heads.count == 1)
        #expect(head.digest == c.digest)
        #expect(lineage.isOnPath(FakeDigest.of(Data("harvest B".utf8)), to: head))
    }

    @Test func replayingALongSessionAfterItsFirstSnapshotsExpiredKeepsItsLastSaveAtTheTip() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: RecordedDecisions(choosing: .local))
        let session = try #require(await phone.fake.engine.session(id))
        await session.becomePlayable()
        var commits: [SaveCommit] = []
        for day in 1...SavesModule.keptCommits + 1 {
            commits.append(try #require(await session.commitSave(Data("day \(day)".utf8))))
            if day == 1 { try await Task.sleep(for: .milliseconds(20)) }
        }
        await session.kill()
        await phone.sessions.waitUntilSettled(id)
        #expect(await phone.snapshots().count == SavesModule.keptCommits)

        let restarted = try phone.restarted()
        await restarted.sessions.settleUnfinished()
        await restarted.sessions.settleUnfinished()
        #expect(await restarted.sessions.records(of: game.title).map(\.session) == [id])
        let lineage = try await restarted.lineage()
        #expect(lineage.entries.filter { $0.origin == .played }.count == commits.count)
        #expect(lineage.heads.map(\.digest) == [commits.last?.digest])
    }

    @Test(arguments: [true, false])
    func savesBeforeTheFirstFrameOfAGameThatDiedAreNotWaitedFor(killed: Bool) async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        try await phone.play(saving: "first launch")
        let a = try #require(try await phone.play(saving: "harvest A"))
        await phone.fake.engine.setStartsPlayable(false)
        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: RecordedDecisions(choosing: .local))
        let session = try #require(await phone.fake.engine.session(id))
        let b = try #require(await session.commitSave(Data("written while loading".utf8)))
        if killed { await session.kill() } else { await session.end(.crashed(nil)) }
        await phone.sessions.waitUntilSettled(id)
        await phone.fake.engine.setStartsPlayable(true)
        await phone.sessions.settleUnfinished()

        let record = await phone.sessions.records(of: game.title).first { $0.session == id }
        #expect(record != nil)
        #expect(record?.lastSave == nil)
        #expect(try await !phone.lineage().knows(b.digest))
        for _ in 0..<2 {
            let asked = RecordedDecisions(choosing: .offline)
            try await phone.play(asked)
            #expect(await asked.questions.isEmpty)
        }
        #expect(await phone.fake.engine.localSaveData(of: game.title) == Data("harvest A".utf8))
        #expect(try await phone.lineage().heads.map(\.digest) == [a.digest])
    }

    @Test func savesBeforeTheFirstFrameCountOnceItArrives() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setStartsPlayable(false)
        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: RecordedDecisions(choosing: .local))
        let session = try #require(await phone.fake.engine.session(id))
        let early = try #require(await session.commitSave(Data("written while loading".utf8)))
        await session.becomePlayable()
        let later = try #require(await session.commitSave(Data("first harvest".utf8)))
        await session.end(.exited)
        await phone.sessions.waitUntilSettled(id)

        let lineage = try await phone.lineage()
        let head = try #require(lineage.heads.first)
        #expect(lineage.heads.count == 1)
        #expect(head.digest == later.digest)
        #expect(lineage.isOnPath(early.digest, to: head))
        #expect(await phone.sessions.records(of: game.title).first?.lastSave?.digest == later.digest)
    }

    @Test func aGameFollowedAgainAfterARestartKeepsTheCheatsItStartedWith() async throws {
        let scenario = try await FakeScenario.standard(deviceClass: .mac)
        await scenario.cloud.setStatus(.unavailable(.offline))
        let overlays = SwitchableOverlays([SwitchableOverlays.cheats])
        let mac = try Station(scenario.device, cloud: scenario.cloud, overlays: overlays)
        let id = try await mac.sessions.start(LaunchRequest(title: game.title), decisions: RecordedDecisions(choosing: .offline))
        let session = try #require(await mac.fake.engine.session(id))
        await session.becomePlayable()
        let first = try #require(await session.commitSave(Data("with infinite seeds".utf8)))

        await overlays.set([])
        let restarted = try mac.restarted(keepingSaves: false)
        await restarted.sessions.settleUnfinished()
        #expect(await restarted.sessions.current()?.id == id)
        let second = try #require(await session.commitSave(Data("still with infinite seeds".utf8)))
        await session.end(.exited)
        await restarted.sessions.waitUntilSettled(id)

        let snapshots = await restarted.snapshots()
        #expect(snapshots.map(\.digest) == [first.digest, second.digest])
        #expect(snapshots.map(\.clean) == [false, false])
        #expect(await restarted.sessions.records(of: game.title).map(\.session) == [id])
    }
}
