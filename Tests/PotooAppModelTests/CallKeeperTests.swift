import BurrowCore
import BurrowFake
import Foundation
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing
@testable import PotooAppModel

@Suite(.timeLimit(.minutes(1)))
struct CallKeeperTests {
    @Test func aCallRingsAndAnsweringItJoinsWithTheMicrophoneOn() async throws {
        let world = try await World()
        defer { world.close() }
        try world.fake.joinCall(as: world.friend)
        try await eventually { await world.system.shown.count == 1 }
        let call = try #require(await world.system.shown.first)
        #expect(call.link == Scope.pair(world.friend).link && call.name == "call")
        #expect(await world.notifier.posted.filter { $0.kind == .call }.isEmpty)

        #expect(await world.system.ask(.answer, of: call.id))
        #expect(world.voice.call == RunningCall(place: .chat(.pair(world.friend)), phase: .connecting, isMuted: false))
        await world.system.switchAudio(on: true)
        try await eventually { world.voice.isAudioOn }
        world.voice.connect()
        try await eventually { await world.system.connected == [call.id] }
        #expect(await world.system.ask(.mute(true), of: call.id))
        #expect(world.voice.call?.isMuted == true)
        #expect(await world.system.ask(.end, of: call.id))
        #expect(world.voice.call == nil)
    }

    @Test func decliningStopsItOnEveryDevice() async throws {
        let world = try await World()
        defer { world.close() }
        try world.fake.joinCall(as: world.friend)
        try await eventually { await world.system.shown.count == 1 }
        let id = try #require(await world.system.shown.first).id
        #expect(await world.system.ask(.end, of: id))
        #expect(world.voice.call == nil)
        #expect(await world.system.stays == 1)
        for await ringing in world.fake.burrow.calls.ringing {
            #expect(ringing.isEmpty)
            break
        }
    }

    @Test func aCallTakenOnAnotherDeviceStopsHereWithoutAMissedCall() async throws {
        let world = try await World()
        defer { world.close() }
        try world.fake.joinCall(as: world.friend)
        try await eventually { await world.system.shown.count == 1 }
        let id = try #require(await world.system.shown.first).id
        try await world.fake.burrow.calls.decline(.pair(world.friend), until: nil)
        try await eventually { await world.system.ended[id] == .answeredElsewhere }
        #expect(await world.notifier.posted.filter { $0.kind == .call }.isEmpty)
    }

    @Test func anAnswerThatLeadsNowhereEndsTheCall() async throws {
        let world = try await World(patience: .init(joining: .milliseconds(100)), voice: SilentVoice())
        defer { world.close() }
        try world.fake.joinCall(as: world.friend)
        try await eventually { await world.system.shown.count == 1 }
        let id = try #require(await world.system.shown.first).id
        #expect(await world.system.ask(.answer, of: id))
        try await eventually { await world.system.ended[id] == .failed }
    }

    @Test func aSystemThatLostItsCallsLeavesNoneRunning() async throws {
        let world = try await World()
        defer { world.close() }
        try world.fake.joinCall(as: world.friend)
        try await eventually { await world.system.shown.count == 1 }
        let id = try #require(await world.system.shown.first).id
        #expect(await world.system.ask(.answer, of: id))
        await world.system.reset()
        try await eventually { world.voice.call == nil }
    }

    @Test func withoutAVoiceNothingTellsOfACall() async throws {
        let world = try await World(voice: nil)
        defer { world.close() }
        try world.fake.joinCall(as: world.friend)
        let last = world.fake.receive(.text("Hi"), from: world.friend)
        try await eventually { await world.notifier.posted.contains { $0.kind == .message } }
        #expect(last.id.scope == .pair(world.friend))
        #expect(await world.system.shown.isEmpty)
        #expect(await world.notifier.posted.filter { $0.kind == .call }.isEmpty)
    }

    @Test func joiningInPotooAnswersTheSystemsCallMutedAndStartingOneShowsIt() async throws {
        let world = try await World()
        defer { world.close() }
        try world.fake.joinCall(as: world.friend)
        try await eventually { await world.system.shown.count == 1 }
        let id = try #require(await world.system.shown.first).id
        await world.voice.join(.pair(world.friend), isMuted: true)
        try await eventually { await world.system.answered == [id] }
        try await eventually { await world.system.muted == [id] }
        world.voice.end(.offline)
        try await eventually { await world.system.ended[id] == .failed }
        #expect(await world.system.started.isEmpty)

        let group = try #require(world.fake.burrow.friends.directory.myGroups.first).id
        await world.voice.join(.group(group), isMuted: true)
        try await eventually { await world.system.started.count == 1 }
        #expect(await world.system.shown.map(\.link) == [Scope.group(group).link])
    }

    @Test func aCallThatCannotBeJoinedLeavesTheSystemsCallBeforeItRunning() async throws {
        let world = try await World()
        defer { world.close() }
        await world.voice.join(.pair(world.friend), isMuted: true)
        try await eventually { await world.system.started.count == 1 }
        let id = try #require(await world.system.started.first)
        world.voice.refuse(.chat(.group(try #require(world.fake.burrow.friends.directory.myGroups.first).id)), .callFull)
        world.voice.connect()
        try await eventually { await world.system.connected == [id] }
        #expect(await world.system.ended.isEmpty)
        #expect(await world.system.started.count == 1)
    }

    @Test func whereTheSystemCannotRingANotificationTellsOfTheCall() async throws {
        let world = try await World()
        defer { world.close() }
        await world.system.refuse(.cancelled)
        try world.fake.joinCall(as: world.friend)
        try await eventually { await world.notifier.posted.contains { $0.kind == .call && $0.body == "calling" } }
        let call = try #require(world.notices.callsRinging.first)
        #expect(call.scope == .pair(world.friend))
        #expect(await world.notices.decline(call) == nil)
        try await eventually { world.notices.callsRinging.isEmpty }
        try await eventually { await !world.notifier.posted.contains { $0.kind == .call } }
    }
}

@MainActor
private struct World {
    let fake = FakeBurrow()
    let voice: FakeVoice
    let system: FakeSystemCalls
    let notifier: FakeNotifier
    let friend: PersonID
    let keeper: CallKeeper?
    let notices: Notices
    private let running: Task<Void, Never>

    init(patience: CallKeeper.Patience = .init(), voice: (any Voice)? = FakeVoice()) async throws {
        self.voice = voice as? FakeVoice ?? FakeVoice()
        let device = try await FakeScenario.preview(deviceClass: .iPhone).device
        let app = AppModel(services: TestWorld.services(on: device, burrow: .ready(fake.burrow), voice: voice))
        notices = app.notices
        keeper = notices.calls
        keeper?.patience = patience
        app.notices.settle = .milliseconds(20)
        app.notices.wording = { notice in
            if case .call(_, _, let isMissed) = notice { NoticeText(title: "call", body: isMissed ? "missed" : "calling") } else { NoticeText(title: "", body: "") }
        }
        (system, notifier) = (device.calls, device.notifier)
        friend = try #require(fake.burrow.friends.directory.friends.first { !$0.isMuted }).id
        running = Task { await app.run() }
        let notifier = notifier
        try await eventually { await notifier.permission() != .undecided }
    }

    func close() { running.cancel() }
}

private struct SilentVoice: Voice {
    var running: AsyncStream<RunningCall?> { AsyncStream { $0.yield(nil) } }
    var company: AsyncStream<CallCompany> { AsyncStream { $0.yield(CallCompany()) } }
    func join(_ place: CallPlace, isMuted: Bool) async {}
    func leave() async {}
    func setMuted(_ isMuted: Bool) async {}
    func audioActivated() async {}
    func audioDeactivated() async {}
}
