import Foundation
import Synchronization

/// Fans change events out to any number of subscribers.
///
/// Events are nudges, not the record: a subscriber that falls behind keeps the newest events
/// and drops older ones, then reads current state from the owner. Each `subscribe()` returns
/// its own stream; cancelling the consuming task ends that subscription only.
///
/// Nothing reaches a stream while the lock is held. A yield can wait for the reading task's
/// status lock, and cancelling that task holds its status lock while the stream's termination
/// handler takes this lock, so yielding under it can deadlock.
public final class EventHub<Event: Sendable>: Sendable {
    private let subscribers = Mutex<[UUID: AsyncStream<Event>.Continuation]>([:])
    private let keep: Int

    public init(keepingNewest keep: Int = 64) {
        self.keep = keep
    }

    public func subscribe() -> AsyncStream<Event> {
        let (stream, continuation) = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .bufferingNewest(keep))
        let id = UUID()
        continuation.onTermination = { [weak self] _ in
            _ = self?.subscribers.withLock { $0.removeValue(forKey: id) }
        }
        subscribers.withLock { $0[id] = continuation }
        return stream
    }

    public func send(_ event: Event) {
        for continuation in subscribers.withLock({ Array($0.values) }) {
            continuation.yield(event)
        }
    }

    /// Ends every subscription, for an owner that is shutting down.
    public func finish() {
        for continuation in subscribers.withLock({ Array($0.values) }) {
            continuation.finish()
        }
    }
}
