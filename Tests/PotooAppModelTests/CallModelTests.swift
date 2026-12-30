import BurrowCore
import BurrowFake
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing
@testable import PotooAppModel

struct CallModelTests {
    @Test func theCallAndItsGamesAreShownUntilItEnds() async throws {
        let scenario = try await FakeScenario.standard()
        let voice = FakeVoice(), games = FakeGameSharing()
        let app = AppModel(services: TestWorld.services(on: scenario.device, voice: voice, sharing: games))
        let calls = try #require(app.calls)
        let following = Task { await calls.follow() }
        defer { following.cancel() }
        await calls.join(.chat(.pair(FakeBurrow().me)))
        try await eventually { calls.call?.phase == .connecting }
        #expect(!calls.canShare)
        _ = try await scenario.device.sessions.start(LaunchRequest(title: FakeSamples.lanternValley.title), decisions: FakeLaunchDecisions())
        try await eventually { calls.canShare && calls.canBePlayedAlong }

        games.refuse(.engineTooOldToShare)
        await calls.share()
        #expect(calls.failure == .engineTooOldToShare)
        games.refuse(nil)
        await calls.share()
        #expect(calls.failure == nil)
        try await eventually { calls.sharing.own != nil }

        await scenario.device.sessions.stop()
        try await eventually { !calls.canShare && !calls.canBePlayedAlong }

        voice.end(.callDropped)
        try await eventually { calls.call == nil && calls.failure == .callDropped }
    }
}
