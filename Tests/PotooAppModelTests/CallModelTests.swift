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

        let me = FakeBurrow().me
        let friend = PeerDevice(person: me, device: try #require(DeviceID(me.description)))
        voice.gather(CallCompany(people: [VoicePerson(peer: friend, isMuted: false, isSilenced: false)], talking: [friend]))
        try await eventually { calls.isTalking(friend) && calls.company.people.count == 1 }
        games.offer([SharedGame(from: friend, title: "0100000000010000", name: "Lantern Valley")])
        try await eventually { calls.sharing.offered.count == 1 }
        calls.watching = calls.sharing.offered.first
        games.offer([])
        try await eventually { calls.watching == nil }

        games.refuse(.engineTooOldToShare)
        await calls.share()
        #expect(calls.failure == .engineTooOldToShare)
        games.refuse(nil)
        await calls.share()
        #expect(calls.failure == nil)
        try await eventually { calls.sharing.own != nil }

        await scenario.device.sessions.stop()
        try await eventually { !calls.canShare && !calls.canBePlayedAlong }

        voice.refuse(.chat(.own), .callFull)
        try await eventually { calls.failure == .callFull }
        #expect(calls.call != nil)

        voice.end(.callDropped)
        try await eventually { calls.call == nil && calls.failure == .callDropped }
    }
}
