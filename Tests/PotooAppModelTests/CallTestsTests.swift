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

    private func tests(_ sound: FakeSoundTesting? = nil, app: String = "1") -> CallTests {
        CallTests(sound: sound, app: app, device: device, store: store) { false }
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

    @Test func packetsToAnOwnDeviceAreMeasured() async throws {
        let fake = FakeBurrow()
        let burrow = fake.burrow
        let tests = tests()
        let other = try #require(burrow.identity.devices.all.first { !$0.isThisDevice })
        tests.moved(to: .wifi)
        tests.testConnection(with: other, on: burrow)
        try await eventually { tests.connecting == .running && tests.isHeard }
        tests.moved(to: .mobile)
        try await Task.sleep(for: .milliseconds(200))
        tests.stopConnection()
        try await eventually { tests.connecting == .idle }
        let readings = tests.results.connection
        #expect(readings.map(\.network) == [.wifi, .mobile])
        #expect(readings.allSatisfy { $0.sent > 0 && $0.lost == 0 && $0.routes == ["direct"] })
    }

    @Test func aFriendNobodyReachesIsSaid() async throws {
        let fake = FakeBurrow()
        let tests = tests()
        let friend = try #require(fake.burrow.friends.directory.friends.first)
        tests.testConnection(with: friend, on: fake.burrow)
        try await eventually { tests.failure == .offline }
    }
}
