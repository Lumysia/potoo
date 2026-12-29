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

    func check(_ title: TitleID, part: SavePart, expected: Digest?) async throws(Reason) -> SaveCheck {
        checks += 1
        return try await inner.check(title, part: part, expected: expected)
    }

    func standing(of title: TitleID, part: SavePart, expected: Digest?) async throws(Reason) -> SaveStanding {
        try await inner.standing(of: title, part: part, expected: expected)
    }

    func plan(_ title: TitleID, playing slot: UserSlot, decisions: [SavePart: SaveDecision]) async throws(Reason) -> SavePlan {
        if changesLeft > 0 {
            changesLeft -= 1
            throw .cloudChanged
        }
        return try await inner.plan(title, playing: slot, decisions: decisions)
    }

    func keepBeforeMod(_ mod: WorkshopEntryID, of title: TitleID, part: SavePart, build: InstalledBuild) async throws(Reason) {
        try await inner.keepBeforeMod(mod, of: title, part: part, build: build)
    }

    func committed(_ title: TitleID, _ commit: SaveCommit, session: SessionID, gameBuild: GameBuildID) async throws(Reason) {
        try await inner.committed(title, commit, session: session, gameBuild: gameBuild)
    }

    func snapshots(of title: TitleID, part: SavePart) async throws(Reason) -> [SaveSnapshot] { try await inner.snapshots(of: title, part: part) }
    func parts(of title: TitleID, for slot: UserSlot) async -> [SavePart] { await inner.parts(of: title, for: slot) }
    func eraseSaves(of slot: UserSlot) async throws(Reason) { try await inner.eraseSaves(of: slot) }
    func sendWaiting() async { await inner.sendWaiting() }
    func sendWaiting(of title: TitleID) async { await inner.sendWaiting(of: title) }
    func lineage(of title: TitleID, part: SavePart) async throws(Reason) -> SaveLineage { try await inner.lineage(of: title, part: part) }
    func restore(_ snapshot: SaveSnapshot) async throws(Reason) { try await inner.restore(snapshot) }
    func deleteSnapshot(_ snapshot: SaveSnapshot) async throws(Reason) { try await inner.deleteSnapshot(snapshot) }
    func keepOutsideSave(_ folder: URL, of title: TitleID, part: SavePart, digest: Digest, taken: Date) async throws(Reason) {
        try await inner.keepOutsideSave(folder, of: title, part: part, digest: digest, taken: taken)
    }
    func titles() async throws(Reason) -> [TitleID] {
        try await inner.titles()
    }

    func export(_ title: TitleID, playedBy name: String, to folder: URL) async throws(Reason) -> Bool {
        try await inner.export(title, playedBy: name, to: folder)
    }

    func export(_ snapshot: SaveSnapshot, playedBy name: String, to folder: URL) async throws(Reason) {
        try await inner.export(snapshot, playedBy: name, to: folder)
    }

    func findSaves(in source: URL, of title: TitleID?) async throws(Reason) -> [FoundSave] {
        try await inner.findSaves(in: source, of: title)
    }
    func importSave(_ save: FoundSave, of title: TitleID, slot: UserSlot) async throws(Reason) -> SaveVersion? {
        try await inner.importSave(save, of: title, slot: slot)
    }
    func policy(of title: TitleID) async -> SavePolicy { await inner.policy(of: title) }
    func setPolicy(_ policy: SavePolicy) async throws(Reason) { try await inner.setPolicy(policy) }
    nonisolated func changes() -> AsyncStream<SaveChange> { inner.changes() }
}

private func module(on device: FakeDevice, saves: any Saves) throws -> PlaySessionsModule {
    try PlaySessionsModule(database: try DatabaseQueue(), device: device.info, parts: PlaySessionsModule.Parts(
        library: device.library, installer: device.installer, saves: saves, settings: device.settings,
        overlays: [device.workshop], engines: device.engines, rooms: device.rooms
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
