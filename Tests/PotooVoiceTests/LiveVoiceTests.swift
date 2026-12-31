import BurrowCore
import BurrowFake
import BurrowVoice
import Foundation
import PotooBurrow
import PotooInterface
import PotooTestSupport
import Synchronization
import Testing
@testable import PotooVoice

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveVoiceTests {
    @Test func joiningInPotooListensAndTalkingOpensTheMicrophone() async throws {
        let world = try await World()
        await world.voice.join(.pair(world.friend), isMuted: true)
        #expect(world.sound.states == [.call(microphone: false, isOn: false)])
        await world.voice.audioActivated()
        #expect(world.sound.states.last == .call(microphone: false, isOn: true))
        let friend = try world.fake.joinCall(as: world.friend)
        try await eventually { world.last?.phase == .connected }
        try await eventually { world.last?.isMuted == true }

        await world.voice.setMuted(false)
        try await eventually { world.last?.isMuted == false }
        #expect(world.sound.states.last == .call(microphone: true, isOn: true))
        #expect(world.game.asked == [true])
        let heard = Kept<VoicePacket>()
        let hearing = Task { for await packet in friend.packets { heard.add(packet) } }
        defer { hearing.cancel() }
        try await eventually {
            world.speak()
            return !heard.all.isEmpty
        }
        await world.voice.setMuted(true)
        try await eventually { world.last?.isMuted == true }
        #expect(world.sound.states.last == .call(microphone: true, isOn: true))
    }

    @Test func whoIsInTheCallAndWhoTalksIsShown() async throws {
        let world = try await World()
        let company = Kept<CallCompany>()
        let watching = Task { for await now in world.voice.company { company.add(now) } }
        defer { watching.cancel() }
        try world.fake.joinCall(as: world.friend)
        await world.voice.join(.pair(world.friend), isMuted: false)
        try await eventually { company.all.last?.people.count == 2 && company.all.last?.since != nil }
        let me = PeerDevice(person: world.fake.me, device: world.fake.burrow.identity.thisDevice)
        try await eventually {
            world.speak()
            return company.all.last?.talking == [me]
        }
        await world.voice.setMuted(true)
        try await eventually { company.all.last?.talking == [] && company.all.last?.people.first { $0.peer == me }?.isMuted == true }
        await world.voice.leave()
        try await eventually { company.all.last == CallCompany() }
    }

    @Test func answeringStartsWithTheMicrophoneOn() async throws {
        let world = try await World()
        try world.fake.joinCall(as: world.friend)
        await world.voice.join(.pair(world.friend), isMuted: false)
        #expect(world.sound.states.last == .call(microphone: true, isOn: false))
        try await eventually { world.last?.phase == .connected }
        #expect(world.seen.first == RunningCall(place: .chat(.pair(world.friend)), phase: .connecting, isMuted: false))
    }

    @Test func theGameGetsItsSoundBackOnceTheSystemIsDone() async throws {
        let world = try await World()
        await world.voice.join(.pair(world.friend), isMuted: false)
        await world.voice.audioActivated()
        await world.voice.leave()
        #expect(world.sound.states.last == .off)
        try await eventually { world.seen.suffix(2) == [RunningCall(place: .chat(.pair(world.friend)), phase: .ended(nil), isMuted: false), nil] }
        #expect(world.game.asked == [true])
        await world.voice.audioDeactivated()
        #expect(world.game.asked == [true, false])
        await world.voice.leave()
        await world.voice.audioDeactivated()
        #expect(world.game.asked == [true, false])
    }

    @Test func aGameThatKeepsItsSoundLeavesThePlayerListening() async throws {
        let world = try await World()
        world.game.leaves = false
        await world.voice.join(.pair(world.friend), isMuted: true)
        await world.voice.setMuted(false)
        try await eventually { world.last?.isMuted == true && world.last?.mutedBecause == .engineTooOldForCalls }
        #expect(!world.sound.states.contains { $0 != .call(microphone: false, isOn: false) })

        world.game.leaves = true
        await world.voice.setMuted(false)
        try await eventually { world.last?.isMuted == false && world.last?.mutedBecause == nil }
        world.game.leaves = false
        await world.voice.gameStarted()
        try await eventually { world.last?.mutedBecause == .engineTooOldForCalls }
        #expect(world.sound.states.last == .call(microphone: false, isOn: false))
    }

    @Test func withoutTheMicrophonePeopleStillListen() async throws {
        let world = try await World()
        world.sound.allows = false
        await world.voice.join(.pair(world.friend), isMuted: false)
        try await eventually { world.last?.isMuted == true && world.last?.mutedBecause == .microphoneNotAllowed }
    }

    @Test func aCallThatCannotBeJoinedEndsWithItsReason() async throws {
        let world = try await World()
        await world.voice.join(.own, isMuted: true)
        try await eventually { world.seen.count >= 3 }
        try await eventually { world.seen.suffix(2) == [RunningCall(place: .chat(.own), phase: .ended(.malformed), isMuted: true), nil] }
    }

    @Test func nobodyAnsweringEndsTheCall() async throws {
        let world = try await World(patience: LiveVoice.Patience(answering: .milliseconds(50)))
        await world.voice.join(.pair(world.friend), isMuted: true)
        try await eventually { world.seen.count >= 3 && world.seen.last == .some(nil) }
        #expect(world.seen.dropLast().last??.phase == .ended(nil))
    }

    @Test func aLostConnectionMayComeBack() async throws {
        let world = try await World()
        try world.fake.joinCall(as: world.friend)
        await world.voice.join(.pair(world.friend), isMuted: true)
        try await eventually { world.last?.phase == .connected }
        world.fake.hangUp(as: world.friend)
        try await eventually { world.last?.phase == .connecting }
        try world.fake.joinCall(as: world.friend)
        try await eventually { world.last?.phase == .connected }
    }

    @Test func aLostConnectionThatStaysLostEndsTheCall() async throws {
        let world = try await World(patience: LiveVoice.Patience(reconnecting: .milliseconds(20)))
        try world.fake.joinCall(as: world.friend)
        await world.voice.join(.pair(world.friend), isMuted: true)
        try await eventually { world.seen.contains { $0?.phase == .connected } }
        world.fake.hangUp(as: world.friend)
        try await eventually { world.seen.last == .some(nil) }
        #expect(world.seen.dropLast().last??.phase == .ended(.callDropped))
    }

    @Test func anotherCallTakesOverWithoutAPauseBetween() async throws {
        let world = try await World()
        let other = try #require(world.fake.burrow.friends.directory.friends.last).id
        await world.voice.join(.pair(world.friend), isMuted: true)
        await world.voice.join(.pair(other), isMuted: true)
        try world.fake.joinCall(as: other)
        try await eventually { world.last?.phase == .connected }
        #expect(world.last?.scope == .pair(other))
        #expect(!world.seen.dropFirst().contains(nil))
    }

    @Test func theCallChosenLastIsTheOneThatGoesOn() async throws {
        let world = try await World()
        let other = try #require(world.fake.burrow.friends.directory.friends.last).id
        let calls = SlowCalls(world.fake.burrow.calls, slow: .pair(world.friend))
        await world.voice.connect(calls, rooms: { _ throws(Reason) in throw .roomClosed }, as: PeerDevice(person: world.fake.me, device: world.fake.thisDevice))
        await world.voice.join(.pair(world.friend), isMuted: true)
        try await eventually { calls.asked == [.pair(world.friend)] }
        let changing = Task { await world.voice.join(.pair(other), isMuted: true) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(calls.asked == [.pair(world.friend)])
        calls.letGo()
        await changing.value
        #expect(calls.asked == [.pair(world.friend), .pair(other)])
        try world.fake.joinCall(as: other)
        try await eventually { world.last?.phase == .connected && world.last?.scope == .pair(other) }
        #expect(!world.seen.dropFirst().contains(nil))
    }

    @Test func aCallThatCannotBeJoinedLeavesTheOneBeforeAsItWas() async throws {
        let world = try await World()
        let group = Scope.group(try #require(world.fake.burrow.friends.directory.myGroups.first).id)
        for _ in 0..<Limits.callPeople { try world.fake.joinCall(as: FakeBurrow(.fresh("Guest")).me, in: group) }
        let friend = try world.fake.joinCall(as: world.friend)
        await world.voice.join(.pair(world.friend), isMuted: false)
        try await eventually { world.last?.phase == .connected && world.last?.isMuted == false }
        let before = world.last
        let states = world.sound.states
        for (scope, reason) in [(group, Reason.callFull), (.own, .malformed)] {
            await world.voice.join(.chat(scope), isMuted: true)
            try await eventually { world.seen.suffix(2) == [RunningCall(place: .chat(scope), phase: .ended(reason), isMuted: true), before] }
        }
        #expect(world.sound.states == states)
        let heard = Kept<VoicePacket>()
        let hearing = Task { for await packet in friend.packets { heard.add(packet) } }
        defer { hearing.cancel() }
        try await eventually {
            world.speak()
            return !heard.all.isEmpty
        }
    }

    @Test func whoCameTooLateForTheLastPlaceIsTold() async throws {
        let world = try await World()
        world.room.hold(FullLine())
        await world.voice.join(.room("lantern"), isMuted: true)
        try await eventually { world.seen.suffix(2) == [RunningCall(place: .room("lantern"), phase: .ended(.callFull), isMuted: true), nil] }
    }

    @Test func aMutedCallAfterOneSpokenInClosesTheMicrophone() async throws {
        let world = try await World()
        let other = try #require(world.fake.burrow.friends.directory.friends.last).id
        await world.voice.join(.pair(world.friend), isMuted: false)
        await world.voice.join(.pair(other), isMuted: true)
        #expect(world.sound.states.suffix(2) == [.off, .call(microphone: false, isOn: false)])
    }

    @Test func theGameGetsItsSoundBackBetweenTwoCallsOnlyOnceTheSystemIsDoneWithTheFirst() async throws {
        let world = try await World()
        let other = try #require(world.fake.burrow.friends.directory.friends.last).id
        await world.voice.join(.pair(world.friend), isMuted: false)
        await world.voice.audioActivated()
        await world.voice.join(.pair(other), isMuted: true)
        #expect(world.game.asked == [true])
        await world.voice.audioDeactivated()
        #expect(world.game.asked == [true, false])
        await world.voice.audioActivated()
        #expect(world.sound.states.last == .call(microphone: false, isOn: true))
        try await eventually { world.last?.scope == .pair(other) }
    }

    @Test func aCallThatFailsToTakeOverStillEndsTheOneBefore() async throws {
        let world = try await World()
        let other = try #require(world.fake.burrow.friends.directory.friends.last).id
        let people = Kept<[VoicePerson]>()
        let watching = Task { [calls = world.fake.burrow.calls, friend = world.friend] in
            for await list in calls.people(in: .pair(friend)) { people.add(list) }
        }
        defer { watching.cancel() }
        await world.voice.join(.pair(world.friend), isMuted: true)
        try await eventually { people.all.last?.isEmpty == false }
        world.sound.refuses = [.call(microphone: false, isOn: false)]
        await world.voice.join(.pair(other), isMuted: true)
        try await eventually { people.all.last?.isEmpty == true }
    }

    @Test func mutingBeforeTheGameHasLeftItsSoundGivesItBack() async throws {
        let world = try await World()
        await world.voice.join(.pair(world.friend), isMuted: true)
        world.game.isSlow = true
        let unmuting = Task { await world.voice.setMuted(false) }
        try await eventually { world.game.asked == [true] }
        await world.voice.setMuted(true)
        world.game.isSlow = false
        await unmuting.value
        #expect(world.game.asked == [true, false])
        try await eventually { world.last?.isMuted == true }
    }

    @Test func aMicrophoneThatFailsToOpenGivesTheGameItsSoundBack() async throws {
        let world = try await World()
        await world.voice.join(.pair(world.friend), isMuted: true)
        world.sound.refuses = [.call(microphone: true, isOn: false)]
        await world.voice.setMuted(false)
        try await eventually { world.last?.mutedBecause == .unsupported }
        #expect(world.game.asked == [true, false])
        #expect(world.sound.states.last == .call(microphone: false, isOn: false))
    }

    @Test func processingStaysOnceItIsOn() {
        #expect(MicrophonePlan(route: .speaker, wasProcessed: false).isProcessed)
        #expect(!MicrophonePlan(route: .bluetooth, wasProcessed: false).isProcessed)
        #expect(!MicrophonePlan(route: .wired, wasProcessed: false).isProcessed)
        #expect(MicrophonePlan(route: .bluetooth, wasProcessed: true).isProcessed)
    }
}

extension LiveVoiceTests {
    @Test func aRoomsVoiceStaysOpenForOnePersonAloneAndEndsWithTheSeat() async throws {
        let world = try await World(patience: LiveVoice.Patience(answering: .milliseconds(20), reconnecting: .milliseconds(20)))
        let hosted = try await world.fake.burrow.live.openRoom(access: .allFriends, guestLimit: 3)
        world.room.hold(hosted)
        await world.voice.join(.room("lantern"), isMuted: true)
        try await eventually { world.last?.phase == .connected }
        try await Task.sleep(for: .milliseconds(80))
        #expect(world.last == RunningCall(place: .room("lantern"), phase: .connected, isMuted: true))
        #expect(world.sound.states.last == .room(microphone: false))

        await world.voice.setMuted(false)
        #expect(world.sound.states.last == .room(microphone: true))
        #expect(world.game.asked == [true])
        await hosted.close()
        try await eventually { world.seen.suffix(2) == [RunningCall(place: .room("lantern"), phase: .ended(nil), isMuted: false), nil] }
        #expect(world.sound.states.last == .off)
        try await eventually { world.game.asked == [true, false] }
    }

    @Test func listeningInARoomNeverAsksTheGameForItsSound() async throws {
        let world = try await World()
        world.room.hold(try await world.fake.burrow.live.openRoom(access: .allFriends, guestLimit: 3))
        await world.voice.join(.room("lantern"), isMuted: true)
        try await eventually { world.last?.phase == .connected }
        await world.voice.leave()
        #expect(world.game.asked.isEmpty)
    }

    @Test func theSoundTestMeasuresAndGivesTheSoundBack() async throws {
        let clock = SoundClock()
        let world = try await World(patience: LiveVoice.Patience(testClock: clock))
        clock.passing { [weak world] in world?.speak(Int($0 / .milliseconds(1)) * 48 / 20) }
        let steps = Kept<SoundTestStep>()
        let reading = try await world.voice.testSound { steps.add($0) }
        #expect(steps.all == [.listen, .quiet, .speak, .hear, .quiet, .reckon])
        #expect(reading.place == .speaker && reading.output == "Speaker" && reading.volume == 0.5)
        #expect(abs(reading.speech + 11) < 1 && reading.unprocessed != nil && reading.watchedGame != nil)
        #expect(world.sound.states == [.off, .room(microphone: true), .off, .unprocessed, .off])
        #expect(world.music.steps == ["play", "play", "play", "stop", "give back"])
    }

    @Test func aMicrophoneWithoutSoundIsSaid() async throws {
        let world = try await World(patience: LiveVoice.Patience(testClock: SoundClock()))
        await #expect(throws: Reason.microphoneSilent) { try await world.voice.testSound { _ in } }
    }

    @Test func aCallEndsASoundTestBeforeItTakesTheSound() async throws {
        let world = try await World()
        let test = Task { try await world.voice.testSound { _ in } }
        try await eventually { world.music.steps == ["play"] }
        await world.voice.join(.pair(world.friend), isMuted: true)
        await #expect(throws: Reason.cancelled) { try await test.value }
        #expect(world.music.steps == ["play", "stop", "give back"])
        #expect(world.sound.states == [.off, .off, .call(microphone: false, isOn: false)])
        await #expect(throws: Reason.busy) { try await world.voice.testSound { _ in } }
    }

    @Test func aRoomThatIsGoneSaysSo() async throws {
        let world = try await World()
        await world.voice.join(.room("lantern"), isMuted: true)
        try await eventually { world.seen.suffix(2) == [RunningCall(place: .room("lantern"), phase: .ended(.roomClosed), isMuted: true), nil] }
    }
}

private final class SlowCalls: Calls {
    private let calls: any Calls
    private let slow: Scope
    private let kept = Mutex<[Scope]>([])
    private let (gate, release) = AsyncStream<Void>.makeStream()

    init(_ calls: any Calls, slow: Scope) { (self.calls, self.slow) = (calls, slow) }

    var asked: [Scope] { kept.withLock { $0 } }
    var ringing: AsyncStream<[RingingCall]> { calls.ringing }

    func letGo() { release.finish() }
    func people(in scope: Scope) -> AsyncStream<[VoicePerson]> { calls.people(in: scope) }
    func decline(_ scope: Scope, until: Date?) async throws(BurrowError) { try await calls.decline(scope, until: until) }
    func standing(of scope: Scope) async -> CallStanding { await calls.standing(of: scope) }

    func join(_ scope: Scope) async throws(BurrowError) -> any VoiceLine {
        kept.withLock { $0.append(scope) }
        if scope == slow { for await _ in gate {} }
        return try await calls.join(scope)
    }
}

private struct FullLine: VoiceLine {
    var people: AsyncStream<[VoicePerson]> { AsyncStream { $0.finish() } }
    var packets: AsyncStream<VoicePacket> { AsyncStream { $0.finish() } }
    var shares: AsyncStream<[GameShare]> { AsyncStream { $0.finish() } }
    var endedBecause: BurrowError? { .full }

    func send(_ frame: VoiceFrame) {}
    func setMuted(_ muted: Bool) {}
    func share(_ details: Data) throws(BurrowError) -> any ShareLine { throw .notAllowed }
    func watch(_ sharer: PeerDevice) -> any WatchedShare { fatalError() }
    func leave() async {}
}

private final class RoomLine: Sendable {
    private let room = Mutex<(any BurrowCore.Room)?>(nil)
    private let ready = Mutex<(any VoiceLine)?>(nil)

    func hold(_ line: any VoiceLine) { ready.withLock { $0 = line } }

    func hold(_ room: any BurrowCore.Room) { self.room.withLock { $0 = room } }

    func line() async throws(Reason) -> any VoiceLine {
        if let line = ready.withLock({ $0 }) { return line }
        guard let room = room.withLock({ $0 }) else { throw .roomClosed }
        do { return try await room.joinVoice() } catch { throw Reason(burrow: error) }
    }
}

@MainActor
private final class World {
    let fake = FakeBurrow()
    let friend: PersonID
    let voice: LiveVoice
    let sound = RecordedSound()
    let game = Game()
    let music = Music()
    let room = RoomLine()
    private let talker = Talker()
    private let shown = Kept<RunningCall?>()
    private let following: Task<Void, Never>

    init(patience: LiveVoice.Patience = LiveVoice.Patience()) async throws {
        friend = try #require(fake.burrow.friends.directory.friends.first).id
        let voice = LiveVoice(sound: sound, talker: talker, mixer: VoiceMixer(), music: music, isSwitchedBySystem: true, patience: patience) { [game] in await game.leave($0) }
        self.voice = voice
        await voice.connect(fake.burrow.calls, rooms: { [room] _ async throws(Reason) in try await room.line() }, as: PeerDevice(person: fake.me, device: fake.burrow.identity.thisDevice))
        following = Task { [shown] in
            for await call in voice.running { shown.add(call) }
        }
        try await eventually { [shown] in !shown.all.isEmpty }
        shown.clear()
    }

    deinit { following.cancel() }

    var seen: [RunningCall?] { shown.all }
    var last: RunningCall? { seen.last ?? nil }

    nonisolated func speak(_ count: Int = 4_800) {
        let samples = (0..<count).map { sin(Float($0) * 0.06) * 0.4 }
        samples.withUnsafeBufferPointer { talker.hear($0) }
    }
}

/// Time that passes at once when someone waits for it, and says how much did.
private final class SoundClock: Clock {
    struct Instant: InstantProtocol {
        var time = Swift.Duration.zero

        func advanced(by duration: Swift.Duration) -> Instant { Instant(time: time + duration) }
        func duration(to other: Instant) -> Swift.Duration { other.time - time }
        static func < (one: Instant, other: Instant) -> Bool { one.time < other.time }
    }

    private let state = Mutex<(now: Instant, passed: @Sendable (Swift.Duration) -> Void)>((Instant(), { _ in }))

    var now: Instant { state.withLock { $0.now } }
    let minimumResolution = Swift.Duration.zero

    func passing(_ passed: @escaping @Sendable (Swift.Duration) -> Void) { state.withLock { $0.passed = passed } }

    func sleep(until deadline: Instant, tolerance: Swift.Duration?) async throws {
        try Task.checkCancellation()
        let (time, passed) = state.withLock { state in
            defer { state.now = max(state.now, deadline) }
            return (state.now.duration(to: deadline), state.passed)
        }
        if time > .zero { passed(time) }
    }
}

private final class Kept<Value: Sendable>: Sendable {
    private let values = Mutex<[Value]>([])

    var all: [Value] { values.withLock { $0 } }
    func add(_ value: Value) { values.withLock { $0.append(value) } }
    func clear() { values.withLock { $0 = [] } }
}

private final class RecordedSound: CallSound {
    private let kept = Mutex<(states: [SoundState], allows: Bool, refuses: Set<SoundState>)>(([], true, []))

    var states: [SoundState] { kept.withLock { $0.states } }
    var allows: Bool {
        get { kept.withLock { $0.allows } }
        set { kept.withLock { $0.allows = newValue } }
    }

    var refuses: Set<SoundState> {
        get { kept.withLock { $0.refuses } }
        set { kept.withLock { $0.refuses = newValue } }
    }

    let route = SoundRoute.speaker
    var routes: AsyncStream<SoundRoute> { AsyncStream { $0.yield(route) } }
    var permission: MicrophonePermission { allows ? .granted : .denied }
    func askForMicrophone() async -> Bool { allows }
    func apply(_ state: SoundState) throws(Reason) {
        guard !refuses.contains(state) else { throw .unsupported }
        kept.withLock { $0.states.append(state) }
    }
}

private final class Music: TestMusic {
    private let kept = Mutex<[String]>([])

    var ports: SoundPorts { SoundPorts(output: "Speaker", input: "Microphone", volume: 0.5) }
    var steps: [String] { kept.withLock { $0 } }
    func play(_ tune: TuneLoop) throws { kept.withLock { $0.append("play") } }
    func stop() { kept.withLock { $0.append("stop") } }
    func giveSessionBack() { kept.withLock { $0.append("give back") } }
}

private final class Game: Sendable {
    private let kept = Mutex<(asked: [Bool], leaves: Bool, isSlow: Bool)>(([], true, false))

    var asked: [Bool] { kept.withLock { $0.asked } }
    var leaves: Bool {
        get { kept.withLock { $0.leaves } }
        set { kept.withLock { $0.leaves = newValue } }
    }

    var isSlow: Bool {
        get { kept.withLock { $0.isSlow } }
        set { kept.withLock { $0.isSlow = newValue } }
    }

    func leave(_ toCall: Bool) async -> Bool {
        kept.withLock { $0.asked.append(toCall) }
        while isSlow, (try? await Task.sleep(for: .milliseconds(5))) != nil {}
        return leaves
    }
}
