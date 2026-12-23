import Foundation
import Synchronization

/// One line per step of the app's long operations (launches, rooms), so a run can be read back
/// afterwards on any device. Lines carry ids, phases, directions, counts, errors and latencies
/// only: never message content, keys or raw identities.
public struct Log: Sendable {
    public let area: String

    public init(_ area: String) {
        self.area = area
    }

    public func note(_ line: String) {
        Self.sink.withLock { $0 }?.write(area: area, line: line, problem: false)
    }

    /// A step that failed or gave up.
    public func problem(_ line: String) {
        Self.sink.withLock { $0 }?.write(area: area, line: line, problem: true)
    }

    /// Runs one step the caller goes on without, and logs why when it fails.
    @discardableResult
    public func attempt<Value>(_ step: String, _ work: () throws -> Value) -> Value? {
        do {
            return try work()
        } catch {
            problem("step=\(step) reason=\(Reason(error).logged)")
            return nil
        }
    }

    /// Runs one step the caller goes on without, and logs why when it fails.
    @discardableResult
    nonisolated(nonsending) public func attempt<Value>(_ step: String, _ work: () async throws -> Value) async -> Value? {
        do {
            return try await work()
        } catch {
            problem("step=\(step) reason=\(Reason(error).logged)")
            return nil
        }
    }

    /// Where every line goes from now on; until the app sets one, lines are dropped.
    public static func send(to sink: (any LogSink)?) {
        self.sink.withLock { $0 = sink }
    }

    private static let sink = Mutex<(any LogSink)?>(nil)
}

/// Where log lines are kept.
public protocol LogSink: Sendable {
    func write(area: String, line: String, problem: Bool)
}

extension Duration {
    /// Whole milliseconds, the unit log lines give latencies in.
    public var milliseconds: Int64 {
        let (seconds, attoseconds) = components
        return seconds * 1000 + attoseconds / 1_000_000_000_000_000
    }
}
