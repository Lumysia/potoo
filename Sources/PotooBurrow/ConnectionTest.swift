import BurrowCore
import Foundation
import PotooInterface
import Synchronization

public enum NetworkKind: String, Codable, Hashable, Sendable {
    case wifi, mobile, wired, other
}

/// How packets the size of a voice's came back while this device was on one network.
public struct ConnectionReading: Codable, Hashable, Sendable {
    public var network: NetworkKind
    public var seconds: Double
    public var sent: Int
    public var returned: Int
    /// The time there and back, in milliseconds.
    public var median: Double?
    public var slowest20th: Double?
    /// The longest time without a packet, which may have begun on the network before.
    public var longestGap: Double
    /// `direct` or `relay`, in the order they were used.
    public var routes: [String]

    public var lost: Double { sent == 0 ? 0 : Double(sent - returned) / Double(sent) }
}

/// Sends packets like a voice's to another device, which returns them.
public final class ConnectionTest: Sendable {
    static let channel: ChannelName = "potoo.connection-test"
    static let hello = Data([1])
    static let largestPacket = 200
    private static let packet = 88

    struct Pace: Sendable {
        var answering: Duration = .seconds(30)
        var packet: Duration = .milliseconds(20)
        /// How long a packet may take before it counts as lost.
        var late: Duration = .seconds(2)
    }

    private struct Stage {
        var network: NetworkKind
        var start: Double
        var routes: [String] = []
    }

    private struct State {
        var sent: [Double] = []
        var returned: [Int: Double] = [:]
        var stages: [Stage]
        var route: String?
        var isOffline = false
    }

    private let line: any Channel
    private let pace: Pace
    private let start = ContinuousClock.now
    private let state: Mutex<State>
    private let tasks = Mutex<[Task<Void, Never>]>([])

    private init(_ line: any Channel, network: NetworkKind, pace: Pace) {
        self.line = line
        self.pace = pace
        state = Mutex(State(stages: [Stage(network: network, start: 0)]))
    }

    deinit { for task in tasks.withLock({ $0 }) { task.cancel() } }

    /// Asks all of `peers` and goes on with the first that takes the test.
    public static func begin(with peers: [PeerDevice], over live: any Live, on network: NetworkKind) async throws(Reason) -> ConnectionTest {
        try await begin(with: peers, over: live, on: network, pace: Pace())
    }

    static func begin(with peers: [PeerDevice], over live: any Live, on network: NetworkKind, pace: Pace) async throws(Reason) -> ConnectionTest {
        guard !peers.isEmpty else { throw .offline }
        let line = await withTaskGroup(of: (any Channel)?.self) { group in
            for peer in peers { group.addTask { await ask(peer, over: live, for: pace.answering) } }
            var taken: (any Channel)?
            for await line in group {
                guard let line else { continue }
                if taken == nil {
                    taken = line
                    group.cancelAll()
                } else {
                    await line.close()
                }
            }
            return taken
        }
        guard !Task.isCancelled else {
            await line?.close()
            throw .cancelled
        }
        guard let line else { throw .connectionTestNotAccepted }
        let test = ConnectionTest(line, network: network, pace: pace)
        test.run()
        return test
    }

    private static func ask(_ peer: PeerDevice, over live: any Live, for time: Duration) async -> (any Channel)? {
        guard let line = try? await live.openChannel(channel, to: peer) else { return nil }
        let answer = Task { () -> Bool in
            guard (try? await line.send(hello)) != nil else { return false }
            do {
                for try await message in line.messages { return message == hello }
            } catch {}
            return false
        }
        let late = Task {
            guard (try? await Task.sleep(for: time)) != nil else { return }
            answer.cancel()
        }
        defer { late.cancel() }
        let isTaken = await withTaskCancellationHandler { await answer.value } onCancel: { answer.cancel() }
        if isTaken { return line }
        await line.close()
        return nil
    }

    public var elapsed: Double { (ContinuousClock.now - start) / .seconds(1) }

    /// Whether packets come back right now.
    public var isHeard: Bool {
        let now = elapsed
        return state.withLock { $0.returned.values.contains { now - $0 < 0.5 } }
    }

    /// Whether this is a change: another network, or the same one after none.
    @discardableResult
    public func moved(to network: NetworkKind?) -> Bool {
        let now = elapsed
        return state.withLock { state in
            guard let network else {
                state.isOffline = true
                return false
            }
            guard state.isOffline || state.stages.last?.network != network else { return false }
            state.isOffline = false
            state.stages.append(Stage(network: network, start: now, routes: state.route.map { [$0] } ?? []))
            return true
        }
    }

    /// Stops, waits for the last packets, unless it is cancelled, and says how each network did.
    public func finish() async -> [ConnectionReading] {
        let end = elapsed
        let tasks = tasks.withLock { $0 }
        tasks.first?.cancel()
        try? await Task.sleep(for: pace.late)
        for task in tasks { task.cancel() }
        await line.close()
        return state.withLock { state in
            state.stages.indices.map { index in
                let next = index + 1 < state.stages.count ? state.stages[index + 1].start : end
                return Self.reading(of: state.stages[index], until: next, sent: state.sent, returned: state.returned)
            }
            .filter { $0.sent > 0 }
        }
    }

    private static func reading(of stage: Stage, until end: Double, sent: [Double], returned: [Int: Double]) -> ConnectionReading {
        let numbers = sent.indices.filter { (stage.start..<end).contains(sent[$0]) }
        let trips = numbers.compactMap { number in returned[number].map { ($0 - sent[number]) * 1000 } }.sorted()
        return ConnectionReading(
            network: stage.network,
            seconds: end - stage.start,
            sent: numbers.count,
            returned: trips.count,
            median: trips.isEmpty ? nil : trips[trips.count / 2],
            slowest20th: trips.isEmpty ? nil : trips[min(trips.count - 1, trips.count * 95 / 100)],
            longestGap: longestGap(from: stage.start, to: end, among: Array(returned.values)),
            routes: stage.routes
        )
    }

    static func longestGap(from start: Double, to end: Double, among times: [Double]) -> Double {
        let before = times.filter { $0 < start }.max() ?? start
        let moments = [before] + times.filter { (start...end).contains($0) }.sorted() + [end]
        return (zip(moments, moments.dropFirst()).map { $1 - $0 }.max() ?? 0) * 1000
    }

    private func run() {
        let line = line
        let sending = Task { [weak self, pace] in
            var next = ContinuousClock.now
            while !Task.isCancelled {
                self?.sendOne()
                next += pace.packet
                try? await Task.sleep(until: next, clock: .continuous)
            }
        }
        let hearing = Task { [weak self] in
            for await packet in line.datagrams { self?.take(packet) }
        }
        let watching = Task { [weak self] in
            for await paths in line.paths { self?.show(paths) }
        }
        tasks.withLock { $0 = [sending, hearing, watching] }
    }

    private func sendOne() {
        let now = elapsed
        let number = state.withLock { state in
            state.sent.append(now)
            return UInt32(state.sent.count - 1)
        }
        let filler = Data((0..<Self.packet - 4).map { _ in UInt8.random(in: 0...255) })
        try? line.sendDatagram(withUnsafeBytes(of: number.bigEndian) { Data($0) } + filler)
    }

    private func take(_ packet: Data) {
        guard packet.count == Self.packet else { return }
        let number = Int(packet.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        let now = elapsed
        state.withLock { state in
            if state.sent.indices.contains(number), state.returned[number] == nil { state.returned[number] = now }
        }
    }

    private func show(_ paths: [NetworkPath]) {
        guard let selected = paths.first(where: \.isSelected) else { return }
        let route = if case .direct = selected.route { "direct" } else { "relay" }
        state.withLock { state in
            state.route = route
            let last = state.stages.count - 1
            if state.stages[last].routes.last != route { state.stages[last].routes.append(route) }
        }
    }
}

/// A connection test another device asks this one for.
public final class ConnectionTestRequest: Sendable, Identifiable {
    /// Nobody tests for longer, so what still arrives then isn't returned.
    private static let longest: Duration = .seconds(600)

    public let id = UUID()
    private let line: any Channel

    /// Nil, with the channel closed, when it isn't about a test.
    public init?(_ line: any Channel) async {
        guard line.name == ConnectionTest.channel else {
            await line.close()
            return nil
        }
        self.line = line
    }

    public var peer: PeerDevice { line.peer }

    public func decline() async { await line.close() }

    /// Returns what arrives until the other side is done.
    public func accept() async {
        guard (try? await line.send(ConnectionTest.hello)) != nil else { return }
        let line = line
        await withTaskGroup { group in
            group.addTask {
                for await packet in line.datagrams where packet.count <= ConnectionTest.largestPacket { try? line.sendDatagram(packet) }
            }
            group.addTask { try? await Task.sleep(for: Self.longest) }
            await group.next()
            group.cancelAll()
        }
        await line.close()
    }

    /// Returns once the other side has given up or was refused.
    public func isWithdrawn() async {
        do { for try await _ in line.messages {} } catch {}
    }
}
