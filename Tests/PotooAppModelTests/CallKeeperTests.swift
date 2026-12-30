import BurrowCore
import BurrowFake
import Foundation
import PotooBell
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
        #expect(world.place.pocket.ring(in: .pair(world.friend), for: world.player, until: .now + 60).isOver)
        #expect(world.place.pocket.ring(in: .pair(world.friend), for: world.player, until: .now + 70).isFirst)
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

    @Test func aReportedCallThatIsOverByTheTimeBurrowCaughtUpStopsAtOnce() async throws {
        let world = try await World()
        defer { world.close() }
        try await world.fake.burrow.calls.decline(.pair(world.friend), until: nil)
        let taken = world.call(UUID())
        await world.system.report(taken)
        try await eventually { await world.system.ended[taken.id] == .answeredElsewhere }
        #expect(await world.notifier.posted.filter { $0.kind == .call }.isEmpty)
    }

    @Test func aReportedCallTheCallerLeftEndsOnceTheirDeviceHadTimeToBeReached() async throws {
        let world = try await World(patience: .init(reaching: .milliseconds(300)))
        defer { world.close() }
        world.fake.receive(start(.now - 30), from: world.friend)
        let call = world.call(UUID())
        await world.system.report(call)
        try await eventually { await world.system.ended[call.id] == .unanswered }
        try await eventually { await world.notifier.posted.contains { $0.kind == .call && $0.body == "missed" } }
    }

    @Test func whatTheExtensionAlreadyTellsOfDoesNotRingToo() async throws {
        let world = try await World()
        defer { world.close() }
        let ring = world.place.pocket.ring(in: .pair(world.friend), for: world.player, until: .now + 60)
        world.place.pocket.showAsNotice(ring.id, in: .pair(world.friend), for: world.player)
        try world.fake.joinCall(as: world.friend)
        try await eventually { world.keeper?.isTold(of: .pair(world.friend)) == true }
        await world.system.report(world.call(UUID()))
        try await eventually { await world.system.ended.count == 1 }
        #expect(await world.system.shown.isEmpty)
        #expect(await world.notifier.posted.filter { $0.kind == .call }.isEmpty)
    }

    @Test func aCallTheExtensionNeverGotToReportRingsHere() async throws {
        let world = try await World(patience: .init(handover: .milliseconds(200)))
        defer { world.close() }
        let ring = world.place.pocket.ring(in: .pair(world.friend), for: world.player, until: .now + 60)
        try world.fake.joinCall(as: world.friend)
        try await eventually { await world.system.shown.map(\.id) == [ring.id] }
    }

    @Test func joiningInPotooBeforeTheSystemRangStartsTheCallThere() async throws {
        let world = try await World()
        defer { world.close() }
        let ring = world.place.pocket.ring(in: .pair(world.friend), for: world.player, until: .now + 60)
        try world.fake.joinCall(as: world.friend)
        try await eventually { world.keeper?.ringingEnd(in: .pair(world.friend)) != nil }
        await world.voice.join(.pair(world.friend), isMuted: true)
        try await eventually { await world.system.started == [ring.id] }
        #expect(await world.system.answered.isEmpty)
        #expect(world.voice.call != nil)
    }

    @Test func aLyingCallerCannotRingForLongerThanAMinute() async throws {
        let world = try await World()
        defer { world.close() }
        await world.system.report(world.call(UUID(), until: .distantFuture))
        try await eventually { world.keeper?.ringingEnd(in: .pair(world.friend)).map { $0 < .now + 61 } == true }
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

    @Test func aCallTheExtensionReportedIsTheSameCall() async throws {
        let world = try await World()
        defer { world.close() }
        let ring = world.place.pocket.ring(in: .pair(world.friend), for: world.player, until: .now + 60)
        #expect(ring.isFirst)
        await world.system.report(world.call(ring.id))
        try world.fake.joinCall(as: world.friend)
        await world.system.report(world.call(UUID()))
        try await eventually { await world.system.ended.count == 1 }
        #expect(await world.system.shown.map(\.id) == [ring.id])
        #expect(await world.system.ask(.answer, of: ring.id))
        #expect(world.voice.call?.scope == .pair(world.friend))
    }

    @Test func aReportedCallThatNobodyKnowsOfEndsInTimeAsMissed() async throws {
        let world = try await World()
        defer { world.close() }
        let call = world.call(UUID(), until: .now + 0.2)
        await world.system.report(call)
        try await eventually { await world.system.ended[call.id] == .unanswered }
        try await eventually { await world.notifier.posted.contains { $0.kind == .call && $0.body == "missed" } }
        var other = world.call(UUID())
        other.player = "player-2"
        await world.system.report(other)
        try await eventually { await world.system.ended[other.id] == .over }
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
    let place = BellPlace(pocket: BellPocket(folder: FileManager.default.temporaryDirectory.appending(path: "bell-\(UUID().uuidString)")), secrets: MemoryBellSecrets())
    let system: FakeSystemCalls
    let notifier: FakeNotifier
    let player: PlayerID
    let friend: PersonID
    let keeper: CallKeeper?
    let notices: Notices
    private let running: Task<Void, Never>

    init(patience: CallKeeper.Patience = .init(), voice: (any Voice)? = FakeVoice()) async throws {
        self.voice = voice as? FakeVoice ?? FakeVoice()
        let device = try await FakeScenario.preview(deviceClass: .iPhone).device
        let app = AppModel(services: TestWorld.services(on: device, burrow: .ready(fake.burrow), bell: place, voice: voice))
        notices = app.notices
        keeper = notices.calls
        keeper?.patience = patience
        app.notices.settle = .milliseconds(20)
        app.notices.wording = { notice in
            if case .call(_, _, let isMissed) = notice { NoticeText(title: "call", body: isMissed ? "missed" : "calling") } else { NoticeText(title: "", body: "") }
        }
        (system, notifier, player) = (device.calls, device.notifier, app.services.player)
        friend = try #require(fake.burrow.friends.directory.friends.first { !$0.isMuted }).id
        running = Task { await app.run() }
        let notifier = notifier
        try await eventually { await notifier.permission() != .undecided }
    }

    func call(_ id: UUID, until: Date = .now + 60) -> SystemCall {
        SystemCall(id: id, name: "Wren", link: Scope.pair(friend).link!, player: player, until: until)
    }

    func close() {
        running.cancel()
        try? FileManager.default.removeItem(at: place.pocket.folder)
    }
}

private func start(_ until: Date) -> MessageContent {
    MessageContent.app(AppPayload(kind: CallStart.kind, version: CallStart.version, bytes: Data([0x1b]) + withUnsafeBytes(of: UInt64(until.timeIntervalSince1970 * 1000).bigEndian) { Data($0) }))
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
