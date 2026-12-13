import Foundation
import GRDB
import PotooFakes
import PotooInterface
import Testing
@testable import PotooPlay

private actor ChangingCloudSaves: Saves {
    let inner: any Saves
    private var changesLeft: Int
    private(set) var checks = 0

    init(_ inner: any Saves, changes: Int) {
        self.inner = inner
        changesLeft = changes
    }

    func check(_ title: TitleID, slot: UserSlot, expected: Digest?) async throws(Reason) -> SaveCheck {
        checks += 1
        return try await inner.check(title, slot: slot, expected: expected)
    }

    func plan(_ title: TitleID, slot: UserSlot, decision: SaveDecision) async throws(Reason) -> SavePlan {
        if changesLeft > 0 {
            changesLeft -= 1
            throw .cloudChanged
        }
        return try await inner.plan(title, slot: slot, decision: decision)
    }

    func committed(_ title: TitleID, _ commit: SaveCommit, session: SessionID, gameBuild: GameBuildID, clean: Bool) async throws(Reason) {
        try await inner.committed(title, commit, session: session, gameBuild: gameBuild, clean: clean)
    }

    func snapshots(of title: TitleID, slot: UserSlot) async -> [SaveSnapshot] { await inner.snapshots(of: title, slot: slot) }
    func restore(_ snapshot: SaveSnapshot) async throws(Reason) { try await inner.restore(snapshot) }
    func policy(of title: TitleID) async -> UserIDPolicy { await inner.policy(of: title) }
    func setPolicy(_ policy: UserIDPolicy, of title: TitleID) async throws(Reason) { try await inner.setPolicy(policy, of: title) }
    nonisolated func changes() -> AsyncStream<SaveChange> { inner.changes() }
}

private func module(on device: FakeDevice, saves: any Saves) throws -> PlaySessionsModule {
    try PlaySessionsModule(database: try DatabaseQueue(), device: device.info, parts: PlaySessionsModule.Parts(
        library: device.library, installer: device.installer, saves: saves, settings: device.settings,
        overlays: device.workshop, engines: device.engines, rooms: device.rooms
    ))
}

@Suite struct CloudChangedTests {
    @Test func aCloudThatChangedAfterTheQuestionIsComparedOnceMore() async throws {
        let scenario = try await FakeScenario.standard()
        let saves = ChangingCloudSaves(scenario.device.saves, changes: 1)
        let sessions = try module(on: scenario.device, saves: saves)
        _ = try await sessions.start(LaunchRequest(title: FakeSamples.lanternValley.title), decisions: FakeLaunchDecisions())
        #expect(await saves.checks == 2)
    }

    @Test func aCloudThatKeepsChangingStopsTheLaunchWithTheReason() async throws {
        let scenario = try await FakeScenario.standard()
        let saves = ChangingCloudSaves(scenario.device.saves, changes: 2)
        let sessions = try module(on: scenario.device, saves: saves)
        await #expect(throws: Reason.cloudChanged) {
            try await sessions.start(LaunchRequest(title: FakeSamples.lanternValley.title), decisions: FakeLaunchDecisions())
        }
        #expect(await sessions.current() == nil)
    }
}
