import Foundation
import Synchronization

/// An ordered log that every new stream first replays, then follows live, so a subscriber
/// that arrives late (or reconnects) misses nothing it is meant to see.
///
/// Elements for which `replays` is false (packets, say) go only to streams already listening.
/// An element that `supersedes` an earlier kept one replaces it, so a late stream gets only the
/// latest progress, not every step of it. After `finish()`, streams end once they have caught up.
public final class ReplayLog<Element: Sendable>: Sendable {
    private struct State {
        var elements: [Element] = []
        var finished = false
        var subscribers: [UUID: AsyncStream<Element>.Continuation] = [:]
    }

    private let state = Mutex(State())
    private let replays: @Sendable (Element) -> Bool
    private let supersedes: @Sendable (Element, Element) -> Bool

    public init(replaying replays: @escaping @Sendable (Element) -> Bool = { _ in true }, supersedes: @escaping @Sendable (_ new: Element, _ old: Element) -> Bool = { _, _ in false }) {
        self.replays = replays
        self.supersedes = supersedes
    }

    public func append(_ element: Element) {
        state.withLock { state in
            guard !state.finished else { return }
            if replays(element) {
                state.elements.removeAll { supersedes(element, $0) }
                state.elements.append(element)
            }
            for continuation in state.subscribers.values {
                continuation.yield(element)
            }
        }
    }

    public func finish() {
        let subscribers = state.withLock { state in
            state.finished = true
            defer { state.subscribers = [:] }
            return Array(state.subscribers.values)
        }
        for continuation in subscribers {
            continuation.finish()
        }
    }

    /// Everything kept so far.
    public var elements: [Element] {
        state.withLock { $0.elements }
    }

    public var isFinished: Bool {
        state.withLock { $0.finished }
    }

    public func stream() -> AsyncStream<Element> {
        let (stream, continuation) = AsyncStream.makeStream(of: Element.self)
        let id = UUID()
        continuation.onTermination = { [weak self] _ in
            _ = self?.state.withLock { $0.subscribers.removeValue(forKey: id) }
        }
        let finished = state.withLock { state in
            for element in state.elements {
                continuation.yield(element)
            }
            if !state.finished { state.subscribers[id] = continuation }
            return state.finished
        }
        if finished { continuation.finish() }
        return stream
    }
}
