import PotooInterface
import Synchronization

/// Keeps every log line in memory, for tests that read what a run logged.
public final class FakeLogSink: LogSink {
    public struct Line: Sendable, Equatable {
        public var area: String
        public var line: String
        public var problem: Bool
    }

    private let kept = Mutex<[Line]>([])

    public init() {}

    public var lines: [Line] { kept.withLock { $0 } }

    public func write(area: String, line: String, problem: Bool) {
        kept.withLock { $0.append(Line(area: area, line: line, problem: problem)) }
    }
}
