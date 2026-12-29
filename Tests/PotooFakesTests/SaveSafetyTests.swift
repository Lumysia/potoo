import Foundation
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing

@Suite(.watchdog(.seconds(20)))
struct SaveSafetyTests {
    let game = FakeSamples.lanternValley

    enum Copies: CaseIterable {
        case cloudOnly
        case both
        case localOnly
    }

    @Test(arguments: Copies.allCases)
    func aForkIsNeverSettledWithoutThePlayer(_ copies: Copies) async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let a = Data("a".utf8)
        let entries = [
            SaveLineageEntry(id: "base", title: game.title, part: .player(.primary), digest: FakeDigest.of("base"), parents: [], device: phone.info.id, gameBuild: nil, at: Date(), origin: .played),
            SaveLineageEntry(id: "a", title: game.title, part: .player(.primary), digest: FakeDigest.of(a), parents: ["base"], device: phone.info.id, gameBuild: nil, at: Date(), origin: .played),
            SaveLineageEntry(id: "b", title: game.title, part: .player(.primary), digest: FakeDigest.of("b"), parents: ["base"], device: "elsewhere", gameBuild: nil, at: Date(), origin: .played),
        ]
        for entry in entries { try await scenario.cloud.append(entry, owner: .person(FakeScenario.player), by: entry.device) }
        if copies != .cloudOnly { await phone.engine.setLocalSave(a, of: game.title) }
        if copies != .localOnly { await scenario.cloud.serverKeeps(a, version: SaveVersion(digest: FakeDigest.of(a), modified: Date(), device: phone.info.id), of: game.title, owner: .person(FakeScenario.player)) }

        await #expect(throws: Reason.cancelled) {
            try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions(saveChoice: nil))
        }
        #expect(try await scenario.cloud.lineage(of: game.title, owner: .person(FakeScenario.player), as: .player(.primary)).heads.map(\.id) == ["a", "b"])

        try await play(phone, choosing: copies == .cloudOnly ? .cloud : .local)
        #expect(try await scenario.cloud.lineage(of: game.title, owner: .person(FakeScenario.player), as: .player(.primary)).heads.map(\.id) == ["a", "b"])
        try await play(phone, choosing: nil)

        await scenario.cloud.serverKeeps(Data("b".utf8), version: SaveVersion(digest: FakeDigest.of("b"), modified: Date(), device: "elsewhere"), of: game.title, owner: .person(FakeScenario.player))
        await #expect(throws: Reason.cancelled) { try await play(phone, choosing: nil) }
        try await play(phone, choosing: .local)
        let lineage = try await scenario.cloud.lineage(of: game.title, owner: .person(FakeScenario.player), as: .player(.primary))
        let choice = try #require(lineage.heads.first)
        #expect(lineage.heads.count == 1)
        #expect(choice.origin == .chosen && choice.source == "a" && Set(choice.parents) == ["a", "b"])
    }

    @Test func aDecisionMadeAgainstAnOlderCloudCopyIsRefused() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        try await play(phone) { await $0.commitSave(Data("a".utf8)) }
        guard case .ready(let decision) = try await phone.saves.check(game.title, part: .player(.primary), expected: nil) else {
            Issue.record("one line of play needs no question")
            return
        }
        let plan = try await phone.saves.plan(game.title, playing: .primary, decisions: [.player(.primary): decision])
        await scenario.cloud.serverKeeps(Data("b".utf8), version: SaveVersion(digest: FakeDigest.of("b"), modified: Date(), device: "elsewhere"), of: game.title, owner: .person(FakeScenario.player))

        await #expect(throws: Reason.cloudChanged) { try await phone.saves.plan(game.title, playing: .primary, decisions: [.player(.primary): decision]) }
        let build = try #require(await phone.installer.state(of: game.title).current)
        await #expect(throws: Reason.cloudChanged) { try await phone.engine.start(SessionPlan(build: build, saves: plan)) }
        #expect(await phone.engine.localSaveData(of: game.title) == Data("a".utf8))
        #expect(await scenario.cloud.stored(game.title, owner: .person(FakeScenario.player))?.data == Data("b".utf8))
    }

    @Test func takingTheCloudCopyKeepsTheLocalOne() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        try await play(phone) { await $0.commitSave(Data("a".utf8)) }
        await phone.engine.setLocalSave(Data("mine".utf8), of: game.title)
        _ = try await phone.saves.plan(game.title, playing: .primary, decisions: [.player(.primary): SaveDecision(choice: .cloud, here: FakeDigest.of("mine"), against: FakeDigest.of("a"))])
        let kept = try #require(try await phone.saves.snapshots(of: game.title, part: .player(.primary)).first { $0.digest == FakeDigest.of("mine") })
        #expect(try Data(contentsOf: kept.location.appendingPathComponent("save")) == Data("mine".utf8))
    }

    @Test func aBuildThatFailsBeforeItsFirstFrameLeavesNoMigratedSave() async throws {
        let (scenario, old) = try await updatedGame()
        let phone = scenario.device
        await phone.engine.setStartsPlayable(false)
        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        await phone.engine.session(id)?.commitSave(Data("migration".utf8))
        await phone.engine.session(id)?.end(.launchFailed(.launchFailed))
        await phone.sessions.waitUntilSettled(id)
        #expect(await phone.installer.state(of: game.title).current?.request == old)
        let report = try await phone.engine.saveReport(of: game.title, part: .player(.primary), cloud: try await scenario.cloud.place(of: game.title, people: [.primary: FakeScenario.player], device: FakeScenario.player))
        #expect(report.local?.digest == FakeDigest.of("original"))

        await phone.engine.setStartsPlayable(true)
        try await play(phone) { _ in }
        #expect(await phone.engine.localSaveData(of: game.title) == Data("original".utf8))
    }

    @Test func aKillBeforeTheFirstFrameKeepsTheUpdateButNotItsSaves() async throws {
        let (scenario, old) = try await updatedGame()
        let phone = scenario.device
        let updated = await phone.installer.state(of: game.title).current?.request
        await phone.engine.setStartsPlayable(false)
        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        await phone.engine.session(id)?.commitSave(Data("migration".utf8))
        await phone.engine.session(id)?.kill()
        await phone.sessions.waitUntilSettled(id)
        await phone.sessions.settleUnfinished()
        let state = await phone.installer.state(of: game.title)
        #expect(state.current?.request == updated && state.awaitingFirstLaunch && state.fallback?.request == old)

        await phone.engine.setStartsPlayable(true)
        try await play(phone) { _ in }
        #expect(await phone.engine.localSaveData(of: game.title) == Data("original".utf8))
        #expect(await !phone.installer.state(of: game.title).awaitingFirstLaunch)
    }

    @Test func aSessionThatEndedWritesNothing() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        let session = try #require(await phone.engine.session(id))
        await session.commitSave(Data("kept".utf8))
        await session.end(.exited)
        await phone.sessions.waitUntilSettled(id)
        #expect(await session.commitSave(Data("late".utf8)) == nil)
        #expect(await phone.engine.localSaveData(of: game.title) == Data("kept".utf8))
    }

    @Test func aLocalOnlySlotKeepsItsHistoryOnTheDevice() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let second = try #require(UserSlot(rawValue: 2))
        let family = phone.sessions(as: second, world: scenario.world)
        let id = try await family.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        await phone.engine.session(id)?.commitSave(Data("family".utf8))
        await phone.engine.session(id)?.end(.exited)
        await family.waitUntilSettled(id)
        #expect(try await scenario.cloud.lineage(of: game.title, owner: .person(FakeScenario.player), as: .player(second)).entries.isEmpty)
    }

    func updatedGame() async throws -> (FakeScenario, BuildRequestID?) {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        try await play(phone) { await $0.commitSave(Data("original".utf8)) }
        let old = await phone.installer.state(of: game.title).current?.request
        var choice = try #require(await phone.library.choice(for: game.title))
        choice.dlc = [game.dlc[0].digest]
        choice.chosen = Date()
        try await phone.library.choose(choice)
        try await phone.installer.prepare(game.title, on: nil)
        try await eventually { await phone.installer.state(of: game.title).current?.request != old }
        return (scenario, old)
    }

    func play(_ device: FakeDevice, choosing choice: SaveChoice?) async throws {
        let id = try await device.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions(saveChoice: choice))
        await device.engine.session(id)?.end(.exited)
        await device.sessions.waitUntilSettled(id)
    }

    func play(_ device: FakeDevice, _ body: (FakeEngineSession) async -> Void) async throws {
        let id = try await device.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        let session = try #require(await device.engine.session(id))
        await body(session)
        await session.end(.exited)
        await device.sessions.waitUntilSettled(id)
    }
}
