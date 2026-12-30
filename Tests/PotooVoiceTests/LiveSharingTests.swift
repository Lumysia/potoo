import BurrowCore
import BurrowFake
import BurrowVoice
import Foundation
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import Synchronization
import Testing
#if canImport(CoreVideo)
import CoreVideo
#endif
@testable import PotooVoice

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveSharingTests {
    @Test func theEngineWorksOnlyWhileSomeoneWatches() async throws {
        let world = try await World()
        let friend = try await world.callWithFriend()
        try await world.sharing.start()
        try await eventually { world.shown.own == OwnShare(title: world.game.title) }
        #expect(await world.session.tap == nil)
        #expect(await world.session.timesShared == 0 && !world.encoder.isWorking)

        let offered = try await first(friend.shares) { !$0.isEmpty }
        let share = friend.watch(try #require(offered.first).from)
        try await eventually { world.shown.own?.viewers.map(\.person) == [world.friend] }
        try await eventually { await world.session.pictureSize == GamePictureSize(side: 1080, framesPerSecond: 60) }
        #expect(world.encoder.isWorking)
        let tap = try #require(await world.session.tap)
        tap.picture(try world.buffer(), at: DispatchTime.now().uptimeNanoseconds)
        let picture = try await first(share.pictures) { _ in true }
        #expect(PictureBytes.unpack(picture, after: nil) == world.encoder.picture)

        share.stop()
        try await eventually { await world.session.tap == nil }
        #expect(world.shown.own?.viewers == [])
        #expect(!world.encoder.isWorking)
    }

    @Test func theGameIsHeardByWhoeverWatches() async throws {
        let world = try await World()
        let friend = try await world.callWithFriend()
        try await world.sharing.start()
        let share = friend.watch(try #require(try await first(friend.shares) { !$0.isEmpty }.first).from)
        try await eventually { await world.session.tap != nil }
        let tap = try #require(await world.session.tap)
        let playing = Task {
            while !Task.isCancelled {
                [Int16](repeating: 9_000, count: 960).withUnsafeBufferPointer {
                    tap.sound(GameSoundPiece(output: 0, samples: $0.baseAddress!, frames: 480, channels: 2, rate: 48_000, time: DispatchTime.now().uptimeNanoseconds + 20_000_000))
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        defer { playing.cancel() }
        _ = try await first(share.sounds) { _ in true }
    }

    @Test func aShareEndsWithItsGameAndWithTheCall() async throws {
        let world = try await World()
        _ = try await world.callWithFriend()
        try await world.sharing.start()
        try await eventually { world.shown.own != nil }
        await world.session.end(.exited)
        try await eventually { world.shown.own == nil }
        await #expect(throws: Reason.sessionEnded) { try await world.sharing.start() }

        try await world.play()
        try await world.sharing.start()
        try await eventually { world.shown.own != nil }
        await world.voice.leave()
        try await eventually { world.shown.own == nil }
        await #expect(throws: Reason.callDropped) { try await world.sharing.start() }
        #expect(await world.session.tap == nil)
    }

    @Test func aShareTheSystemStoppedEnds() async throws {
        let world = try await World()
        let friend = try await world.callWithFriend()
        try await world.sharing.start()
        let share = friend.watch(try #require(try await first(friend.shares) { !$0.isEmpty }.first).from)
        try await eventually { await world.session.tap != nil }
        try #require(await world.session.tap).ended()
        for await _ in share.pictures {}
        try await eventually { world.shown.own == nil }
        #expect(await world.session.tap == nil)
    }

    @Test func aFriendWhoMayPlayAlongPressesInTheGame() async throws {
        let world = try await World()
        let friend = try await world.callWithFriend()
        try await world.sharing.start()
        let share = friend.watch(try #require(try await first(friend.shares) { !$0.isEmpty }.first).from)
        try await eventually { world.shown.own?.viewers.count == 1 }
        let viewer = try #require(world.shown.own?.viewers.first)
        try await world.sharing.letPlay(viewer, true)
        _ = try await first(share.hasPad) { $0 }
        try await eventually { world.shown.own?.players == [viewer] }

        let held = PadState(buttons: [.right, .dpadDown], leftStick: .init(-1, 0.5))
        share.sendInput(PadBytes.pack(held))
        try await eventually { await world.session.received.last == .guest(1, held) }
        try await world.sharing.letPlay(viewer, false)
        try await eventually { world.shown.own?.players == [] }
        #expect(await world.session.received.last == .guest(1, nil))
        await world.sharing.press(held, as: viewer)
        #expect(await world.session.received.last == .guest(1, nil))

        try await world.sharing.letPlay(viewer, true)
        share.stop()
        try await eventually { await world.session.received.last == .guest(1, nil) }

        await world.device.engine.setCapabilities([.sharing])
        await #expect(throws: Reason.engineTooOldForGuests) { try await world.sharing.letPlay(viewer, true) }
    }

    @Test func aStalledGameIsToldOnlyWhatIsHeldNow() async throws {
        let world = try await World()
        let friend = try await world.callWithFriend()
        try await world.sharing.start()
        _ = friend.watch(try #require(try await first(friend.shares) { !$0.isEmpty }.first).from)
        try await eventually { world.shown.own?.viewers.count == 1 }
        let viewer = try #require(world.shown.own?.viewers.first)
        try await world.sharing.letPlay(viewer, true)
        let states = (1...20).map { PadState(leftStick: .init(x: $0, y: 0)) }
        await world.sharing.press(states, as: viewer)
        try await eventually { await world.session.received.last == .guest(1, states.last) }
        #expect(await world.session.received.filter { if case .guest(1, .some) = $0 { true } else { false } }.count == 2)
    }

    @Test func aBuildThatCannotShareSaysSo() async throws {
        let world = try await World()
        await world.device.engine.setCapabilities([])
        await #expect(throws: Reason.engineTooOldToShare) { try await world.sharing.start() }
        let friend = try await world.callWithFriend()
        await #expect(throws: Reason.engineTooOldToShare) { try await world.sharing.start() }
        #expect(world.shown.own == nil)
        #expect(try await first(friend.shares) { _ in true }.isEmpty)
    }

    @Test func watchingSomeoneShowsTheirPicturesUntilTheyStop() async throws {
        let world = try await World()
        let friend = try await world.callWithFriend()
        let whole = SharedPicture(codec: .h264, parameterSets: [Data([1])], isWhole: true, bytes: Data([2, 3]))
        let theirs = try friend.share(ShareDetails(title: "0100000000010000", name: "Lantern Valley").bytes)
        try await eventually { !world.shown.offered.isEmpty }
        let offered = try #require(world.shown.offered.first)
        #expect(offered.name == "Lantern Valley" && offered.from.person == world.friend)

        let watched = try #require(await world.sharing.watch(offered.from))
        _ = try await first(theirs.viewers) { !$0.isEmpty }
        theirs.send(GamePicture(time: 0, isWhole: false, bytes: Data([8])))
        theirs.send(GamePicture(time: 1, isWhole: true, bytes: PictureBytes.pack(whole)))
        theirs.send(GamePicture(time: 2, isWhole: false, bytes: Data([9])))
        theirs.stop()
        var seen: [SharedPicture] = []
        for await picture in watched.pictures { seen.append(picture) }
        #expect(seen == [whole, SharedPicture(codec: .h264, parameterSets: [Data([1])], isWhole: false, bytes: Data([9]))])
        try await eventually { world.shown.offered.isEmpty }
        #expect(await world.sharing.watch(offered.from) == nil)
    }
}

extension LiveSharing {
    fileprivate func press(_ states: PadState..., as viewer: PeerDevice) { press(states, as: viewer) }

    fileprivate func press(_ states: [PadState], as viewer: PeerDevice) {
        for state in states { take(PadInput(from: viewer, state: PadBytes.pack(state)), 1) }
    }
}

private func first<Value: Sendable>(_ values: AsyncStream<Value>, where fits: (Value) -> Bool) async throws -> Value {
    for await value in values where fits(value) { return value }
    throw CancellationError()
}

@MainActor
private final class World {
    let fake = FakeBurrow()
    let friend: PersonID
    let voice = LiveVoice(sound: Silence(), talker: Talker(), mixer: VoiceMixer(), isSwitchedBySystem: true, patience: LiveVoice.Patience()) { _ in true }
    let sharing: LiveSharing
    let device: FakeDevice
    let game = FakeSamples.lanternValley
    let encoder = PlainEncoder()
    private(set) var session: FakeEngineSession!
    private let latest = Mutex(Sharing())
    private var following: [Task<Void, Never>] = []

    init() async throws {
        friend = try #require(fake.burrow.friends.directory.friends.first).id
        device = try await FakeScenario.standard().device
        sharing = LiveSharing(voice: voice, sessions: device.sessions, name: { _ in "Lantern Valley" }) { [encoder] in encoder }
        await voice.connect(fake.burrow.calls, rooms: { _ throws(Reason) in throw .roomClosed }, as: PeerDevice(person: fake.me, device: fake.burrow.identity.thisDevice))
        try await play()
        let sharing = sharing
        following = [
            Task { await sharing.follow() },
            Task { [weak self] in for await now in sharing.sharing { self?.latest.withLock { $0 = now } } },
        ]
    }

    deinit { for task in following { task.cancel() } }

    var shown: Sharing { latest.withLock { $0 } }

    func play() async throws {
        let id = try await device.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        session = try #require(await device.engine.session(id))
    }

    func callWithFriend() async throws -> any VoiceLine {
        let line = try fake.joinCall(as: friend)
        await voice.join(.pair(friend), isMuted: true)
        let isConnected = Mutex(false)
        for await call in voice.running where call?.phase == .connected {
            isConnected.withLock { $0 = true }
            break
        }
        #expect(isConnected.withLock { $0 })
        try await eventually { await sharing.line != nil }
        return line
    }

    func buffer() throws -> GamePictureBuffer {
        #if canImport(CoreVideo)
        var made: GamePictureBuffer?
        CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, nil, &made)
        return try #require(made)
        #else
        return PlainEncoder()
        #endif
    }
}

private final class PlainEncoder: PictureEncoder {
    let picture = SharedPicture(codec: .hevc, parameterSets: [Data([1])], isWhole: true, bytes: Data([2]))
    var isWorking: Bool { works.withLock { $0 } }
    private let works = Mutex(false)
    private let take = Mutex<(@Sendable (SharedPicture, UInt64) -> Void)?>(nil)

    func begin(_ take: @escaping @Sendable (SharedPicture, UInt64) -> Void) { self.take.withLock { $0 = take } }
    func setWorking(_ isWorking: Bool) { works.withLock { $0 = isWorking } }
    func encode(_ buffer: GamePictureBuffer, at time: UInt64) { take.withLock { $0 }?(picture, time) }
    func setBitrate(_ bitrate: Int, framesPerSecond: Int) {}
    func makeWhole() {}
    func end() { take.withLock { $0 = nil } }
}

private struct Silence: CallSound {
    var permission: MicrophonePermission { .granted }
    var route: SoundRoute { .speaker }
    var routes: AsyncStream<SoundRoute> { AsyncStream { $0.finish() } }
    func askForMicrophone() async -> Bool { true }
    func apply(_ state: SoundState) throws(Reason) {}
}
