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

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct CallTestsTests {
    private let store: UserDefaults
    private let device = DeviceInfo(id: "device", deviceClass: .iPhone, os: OSVersion(26, 2), gpuArchitecture: "")

    init() throws { store = try #require(UserDefaults(suiteName: "call-tests-\(UUID().uuidString)")) }

    private func tests(_ sound: FakeSoundTesting? = nil, app: String = "1", lengths: CallTests.Lengths = .init()) -> CallTests {
        CallTests(sound: sound, app: app, device: device, store: store, lengths: lengths) { false }
    }

    @Test func aSoundTestIsKeptWithItsAnswers() async throws {
        var reading = SoundReading(place: .speaker)
        reading.speech = -20
        let tests = tests(FakeSoundTesting(.success(reading)))
        tests.testSound()
        #expect(tests.step == .listen)
        try await eventually { tests.step == nil }
        tests.answer(SoundReading.Music.quieter, on: .speaker)
        #expect(tests.results.sound[.speaker]?.speech == -20)
        let shared = tests.results.shared
        #expect(shared.contains("quieter") && shared.contains("iPhone"))
        #expect(self.tests().results == tests.results)
        #expect(self.tests(app: "2").results.isEmpty)
    }

    @Test func aFailedSoundTestSaysWhy() async throws {
        let tests = tests(FakeSoundTesting(.failure(.microphoneSilent)))
        tests.testSound()
        try await eventually { tests.failure == .microphoneSilent }
        #expect(tests.results.isEmpty)
    }

    @Test func aConnectionTestEndsByItself() async throws {
        let burrow = FakeBurrow().burrow
        let tests = tests(lengths: .init(measuring: .milliseconds(500)))
        let other = try #require(burrow.identity.devices.all.first { !$0.isThisDevice })
        tests.moved(to: .wifi)
        tests.testConnection(with: .device(other.id), on: burrow)
        #expect(tests.connecting == .asking)
        try await eventually { tests.connecting == .idle }
        #expect(tests.readings.map(\.network) == [.wifi])
        #expect(tests.readings.allSatisfy { $0.returned > 0 && $0.routes == ["direct"] })
        #expect(tests.results.connection == tests.readings)
        #expect(!tests.hasMissedSwitch)
    }

    @Test(arguments: [NetworkKind.mobile, .wifi])
    func aChangeOfNetworksIsMeasuredAndEndsTheTest(to network: NetworkKind) async throws {
        let burrow = FakeBurrow().burrow
        let tests = tests(lengths: .init(awaitingSwitch: .seconds(600), measuringSwitch: .milliseconds(500)))
        let other = try #require(burrow.identity.devices.all.first { !$0.isThisDevice })
        tests.moved(to: .wifi)
        tests.testConnection(with: .device(other.id), on: burrow, awaitingSwitch: true)
        try await eventually { tests.connecting == .awaitingSwitch && tests.isHeard }
        tests.moved(to: nil)
        tests.moved(to: network)
        #expect(tests.connecting == .measuringSwitch)
        try await eventually { tests.connecting == .idle }
        #expect(tests.readings.map(\.network) == [.wifi, network])
        #expect(tests.readings.allSatisfy { $0.returned > 0 })
        #expect(!tests.hasMissedSwitch)
    }

    @Test func aChangeThatNeverComesEndsTheTestToo() async throws {
        let burrow = FakeBurrow().burrow
        let tests = tests(lengths: .init(awaitingSwitch: .milliseconds(300)))
        let other = try #require(burrow.identity.devices.all.first { !$0.isThisDevice })
        tests.moved(to: .wifi)
        tests.testConnection(with: .device(other.id), on: burrow, awaitingSwitch: true)
        try await eventually { tests.connecting == .idle }
        #expect(tests.hasMissedSwitch && tests.readings.count == 1)
    }

    @Test func leavingAConnectionTestKeepsNothingAndLetsAnotherBegin() async throws {
        let burrow = FakeBurrow().burrow
        let tests = tests(lengths: .init(measuring: .seconds(600)))
        let other = ConnectionPartner.device(try #require(burrow.identity.devices.all.first { !$0.isThisDevice }).id)
        tests.testConnection(with: other, on: burrow)
        try await eventually { tests.connecting == .measuring }
        tests.leaveConnection(with: other)
        #expect(tests.connecting == .idle && tests.partner == nil)
        tests.testConnection(with: other, on: burrow)
        try await eventually { tests.connecting == .measuring && tests.isHeard }
        #expect(tests.results.isEmpty && tests.failure == nil)
        tests.leaveConnection(with: other)
    }

    @Test func aFriendNobodyReachesIsSaid() async throws {
        let fake = FakeBurrow()
        let tests = tests()
        let friend = try #require(fake.burrow.friends.directory.friends.first)
        tests.testConnection(with: .friend(friend.id), on: fake.burrow)
        try await eventually { tests.failure == .offline }
    }
}
