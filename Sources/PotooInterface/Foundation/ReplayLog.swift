import Foundation
import Synchronization

/// An ordered log that every new stream first replays, then follows live, so a subscriber
/// that arrives late (or reconnects) misses nothing it is meant to see.
///
/// Elements for which `replays` is false (packets, say) go only to streams already listening.
/// An element that `supersedes` an earlier kept one replaces it, so a late stream gets only the
/// latest progress, not every step of it. After `finish()`, streams end once they have caught up.
///
/// One lock keeps the log and the order of what streams see; subscribers sit behind a second
/// lock that nothing holds while yielding. A stream's termination handler takes only that second
/// lock: cancelling a reading task holds the task's status lock while the handler runs, and a
/// yield to the same task waits for that status lock, so a handler needing the lock held while
/// yielding would deadlock.
public final class ReplayLog<Element: Sendable>: Sendable {
    private struct Log {
        var elements: [Element] = []
        var finished = false
    }

    private let log = Mutex(Log())
    private let subscribers = Mutex<[UUID: AsyncStream<Element>.Continuation]>([:])
    private let replays: @Sendable (Element) -> Bool
    private let supersedes: @Sendable (Element, Element) -> Bool

    public init(replaying replays: @escaping @Sendable (Element) -> Bool = { _ in true }, supersedes: @escaping @Sendable (_ new: Element, _ old: Element) -> Bool = { _, _ in false }) {
        self.replays = replays
        self.supersedes = supersedes
    }

    public func append(_ element: Element) {
        log.withLock { log in
            guard !log.finished else { return }
            if replays(element) {
                log.elements.removeAll { supersedes(element, $0) }
                log.elements.append(element)
            }
            for continuation in subscribers.withLock({ Array($0.values) }) {
                continuation.yield(element)
            }
        }
    }

    public func finish() {
        log.withLock { log in
            log.finished = true
            let ending = subscribers.withLock { subscribers in
                defer { subscribers = [:] }
                return Array(subscribers.values)
            }
            for continuation in ending {
                continuation.finish()
            }
        }
    }

    /// Everything kept so far.
    public var elements: [Element] {
        log.withLock { $0.elements }
    }

    public var isFinished: Bool {
        log.withLock { $0.finished }
    }

    public func stream() -> AsyncStream<Element> {
        let (stream, continuation) = AsyncStream.makeStream(of: Element.self)
        let id = UUID()
        continuation.onTermination = { [weak self] _ in
            _ = self?.subscribers.withLock { $0.removeValue(forKey: id) }
        }
        log.withLock { log in
            for element in log.elements {
                continuation.yield(element)
            }
            if log.finished {
                continuation.finish()
            } else {
                subscribers.withLock { $0[id] = continuation }
            }
        }
        return stream
    }
}
