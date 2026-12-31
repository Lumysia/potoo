import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

public struct CallTestResults: Codable, Hashable, Sendable {
    public var app: String
    public var device: DeviceClass
    public var system: OSVersion
    public var sound: [SoundPlace: SoundReading] = [:]
    public var connection: [ConnectionReading] = []

    public var isEmpty: Bool { sound.isEmpty && connection.isEmpty }

    /// What the player hands on: numbers, and nothing of who they are or whom they tested with.
    public var shared: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

public enum ConnectionPartner: Hashable, Sendable {
    case device(DeviceID), friend(PersonID)
}

/// Tries out this device's sound and its connection the way calls use them.
@Observable
public final class CallTests {
    public enum Connecting: Hashable, Sendable {
        case idle, asking, measuring
        /// Goes on until this device changes networks.
        case awaitingSwitch
        case measuringSwitch
        /// The last packets are still on their way.
        case finishing
    }

    struct Lengths: Sendable {
        var measuring: Duration = .seconds(10)
        var awaitingSwitch: Duration = .seconds(60)
        var measuringSwitch: Duration = .seconds(10)
    }

    static let key = "callTests"

    public private(set) var results: CallTestResults
    public private(set) var place: SoundPlace?
    public private(set) var step: SoundTestStep?
    public private(set) var connecting = Connecting.idle
    /// How much of the current step's time is over.
    public private(set) var progress = 0.0
    public private(set) var isHeard = false
    public private(set) var partner: ConnectionPartner?
    /// What the last test with the partner found.
    public private(set) var readings: [ConnectionReading] = []
    /// The test waited for a change of networks, and none came.
    public private(set) var hasMissedSwitch = false
    public var failure: Reason?

    private let sound: (any SoundTesting)?
    private let isBusy: @MainActor () -> Bool
    private let store: UserDefaults
    private let lengths: Lengths
    private var network: NetworkKind?
    private var testing: Task<Void, Never>?
    private var connection: Task<Void, Never>?
    private var running: ConnectionTest?

    init(sound: (any SoundTesting)?, app: String, device: DeviceInfo, store: UserDefaults = .standard, lengths: Lengths = Lengths(), isBusy: @escaping @MainActor () -> Bool) {
        self.sound = sound
        self.isBusy = isBusy
        self.store = store
        self.lengths = lengths
        let kept = store.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(CallTestResults.self, from: $0) }
        var results = CallTestResults(app: app, device: device.deviceClass, system: device.os)
        if let kept, kept.app == results.app, kept.system == results.system { results = kept }
        self.results = results
    }

    public var isOffered: Bool { sound != nil }
    public var isRunning: Bool { step != nil || connecting != .idle }

    // MARK: Sound

    /// A call or a game has the sound now.
    public var isSoundTaken: Bool { isBusy() }

    public func followPlace() async {
        guard let sound else { return }
        for await place in sound.places { self.place = place }
    }

    public func testSound() {
        guard let sound, testing == nil else { return }
        failure = nil
        step = .listen
        testing = Task {
            let (steps, changes) = AsyncStream<SoundTestStep>.makeStream()
            let showing = Task { for await step in steps { self.step = step } }
            var reading: SoundReading?
            let failed = await attempt { reading = try await sound.testSound { changes.yield($0) } }
            changes.finish()
            await showing.value
            if let reading {
                results.sound[reading.place] = reading
                keep()
            }
            if failed != .cancelled { failure = failed }
            step = nil
            testing = nil
        }
    }

    public func stopSound() { testing?.cancel() }

    public func answer(_ music: SoundReading.Music, on place: SoundPlace) {
        results.sound[place]?.musicAnswer = music
        keep()
    }

    public func answer(_ speech: SoundReading.Speech, on place: SoundPlace) {
        results.sound[place]?.speechAnswer = speech
        keep()
    }

    // MARK: Connection

    /// This person's other devices that can take a test now, and the one being tested with.
    public func devices(on burrow: Burrow) -> [Device] {
        burrow.identity.devices.all.filter { !$0.isThisDevice && ($0.presence.isOnline || partner == .device($0.id)) }
    }

    public func friends(on burrow: Burrow) -> [Person] {
        burrow.friends.directory.friends.filter { $0.presence.isOnline || partner == .friend($0.id) }
    }

    /// Ends by itself, sooner or later depending on `awaitingSwitch`.
    public func testConnection(with partner: ConnectionPartner, on burrow: Burrow, awaitingSwitch: Bool = false) {
        let before = connection
        before?.cancel()
        self.partner = partner
        failure = nil
        readings = []
        hasMissedSwitch = false
        connecting = .asking
        connection = Task {
            await before?.value
            let failed = await attempt {
                let test = try await ConnectionTest.begin(with: await peers(of: partner, on: burrow), over: burrow.live, on: network ?? .other)
                let readings = await measure(with: test, awaitingSwitch: awaitingSwitch)
                try Task.checkCancellation()
                self.readings = readings
                results.connection = readings
                keep()
            }
            guard !Task.isCancelled else { return }
            failure = failed
            end()
        }
    }

    private func peers(of partner: ConnectionPartner, on burrow: Burrow) async -> [PeerDevice] {
        switch partner {
        case .device(let device): [PeerDevice(person: burrow.identity.me, device: device)]
        case .friend(let friend): await burrow.network.check().peers.keys.filter { $0.person == friend }
        }
    }

    private func measure(with test: ConnectionTest, awaitingSwitch: Bool) async -> [ConnectionReading] {
        guard !Task.isCancelled else { return await test.finish() }
        test.moved(to: network)
        running = test
        await pass(awaitingSwitch ? .awaitingSwitch : .measuring, for: awaitingSwitch ? lengths.awaitingSwitch : lengths.measuring)
        if connecting == .measuringSwitch {
            await pass(.measuringSwitch, for: lengths.measuringSwitch)
        } else if !Task.isCancelled {
            hasMissedSwitch = awaitingSwitch
        }
        if !Task.isCancelled {
            running = nil
            connecting = .finishing
        }
        return await test.finish()
    }

    /// Returns after `time`, when another step has begun, or when the test is cancelled.
    private func pass(_ step: Connecting, for time: Duration) async {
        guard !Task.isCancelled else { return }
        connecting = step
        progress = 0
        let start = ContinuousClock.now
        while connecting == step, progress < 1, (try? await Task.sleep(for: .milliseconds(100))) != nil {
            progress = min((ContinuousClock.now - start) / time, 1)
            isHeard = running?.isHeard == true
        }
    }

    /// Ends a test with `partner` early and keeps nothing of it.
    public func stopConnection(with partner: ConnectionPartner) {
        guard self.partner == partner else { return }
        connection?.cancel()
        end()
    }

    public func leaveConnection(with partner: ConnectionPartner) {
        guard self.partner == partner else { return }
        stopConnection(with: partner)
        self.partner = nil
    }

    private func end() {
        running = nil
        isHeard = false
        connecting = .idle
    }

    public func moved(to network: NetworkKind?) {
        self.network = network
        if running?.moved(to: network) == true, connecting == .awaitingSwitch { connecting = .measuringSwitch }
    }

    private func keep() { store.set(try? JSONEncoder().encode(results), forKey: Self.key) }
}

/// Answers the connection tests other devices ask for: this person's own at once, a friend's when
/// the player says so.
@Observable
public final class ConnectionTestAnswers {
    public private(set) var asking: ConnectionTestRequest?
    private let identity: IdentityModel
    private let isPlaying: @MainActor () -> Bool

    init(identity: IdentityModel, isPlaying: @escaping @MainActor () -> Bool) {
        self.identity = identity
        self.isPlaying = isPlaying
    }

    func follow() async {
        for await burrow in Observations({ self.identity.burrow }) {
            guard let burrow else { continue }
            for await line in burrow.live.incomingChannels {
                Task { await self.meet(line, me: burrow.identity.me) }
            }
        }
    }

    public var friend: Person? {
        asking.flatMap { identity.burrow?.friends.directory.people[$0.peer.person] }
    }

    private func meet(_ line: any Channel, me: PersonID) async {
        guard let request = await ConnectionTestRequest(line) else { return }
        if request.peer.person == me { return await request.accept() }
        guard asking == nil, !isPlaying() else { return await request.decline() }
        asking = request
        await request.isWithdrawn()
        if asking?.id == request.id { asking = nil }
    }

    public func answer(_ takes: Bool) {
        guard let request = asking else { return }
        asking = nil
        Task { if takes { await request.accept() } else { await request.decline() } }
    }
}
