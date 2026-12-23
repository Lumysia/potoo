import Synchronization

/// Lets work under one key run one piece at a time, in the order it asked; work under different
/// keys doesn't wait for each other. An actor needs it where one decision spans several awaits,
/// since other calls run in between.
///
/// Work must not take a turn of its own key inside its turn: it would wait for itself.
public final class Turns<Key: Hashable & Sendable>: Sendable {
    private let waiting = Mutex<[Key: [CheckedContinuation<Void, Never>]]>([:])

    public init() {}

    /// Runs `work` once everything that asked for `key` before it has ended.
    public func take<Value, Failure: Error>(_ key: Key, _ work: () async throws(Failure) -> Value) async throws(Failure) -> Value {
        await enter(key)
        defer { leave(key) }
        return try await work()
    }

    /// How many wait for `key` now, besides the one whose turn it is.
    public func waiting(for key: Key) -> Int {
        waiting.withLock { $0[key]?.count ?? 0 }
    }

    private func enter(_ key: Key) async {
        await withCheckedContinuation { turn in
            let isFree = waiting.withLock { waiting in
                guard waiting[key] != nil else {
                    waiting[key] = []
                    return true
                }
                waiting[key]?.append(turn)
                return false
            }
            if isFree { turn.resume() }
        }
    }

    private func leave(_ key: Key) {
        let next = waiting.withLock { waiting -> CheckedContinuation<Void, Never>? in
            guard waiting[key]?.isEmpty == false else {
                waiting[key] = nil
                return nil
            }
            return waiting[key]?.removeFirst()
        }
        next?.resume()
    }
}

/// The key of work that has only one line to wait in.
public enum Everything: Hashable, Sendable {
    case everything
}
