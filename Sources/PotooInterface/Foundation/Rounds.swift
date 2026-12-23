import Synchronization

/// Runs the same work for any number of callers, never twice at once: calls made during a round
/// share the next one. A call returns only after a round that began after it, so the caller's own
/// change was seen, and a burst of changes costs one more round, not one each.
///
/// The work must not run its own rounds: it would wait for itself.
public final class Rounds: Sendable {
    private enum Part {
        case lead
        case covered
    }

    private struct State {
        var isRunning = false
        var next: [CheckedContinuation<Part, Never>] = []
    }

    private let state = Mutex(State())

    public init() {}

    public func run(_ work: () async -> Void) async {
        let part = await withCheckedContinuation { caller in
            let leads = state.withLock { state in
                guard state.isRunning else {
                    state.isRunning = true
                    return true
                }
                state.next.append(caller)
                return false
            }
            if leads { caller.resume(returning: .lead) }
        }
        guard part == .lead else { return }
        let covered = state.withLock { state in
            defer { state.next = [] }
            return state.next
        }
        await work()
        let lead = state.withLock { state -> CheckedContinuation<Part, Never>? in
            guard !state.next.isEmpty else {
                state.isRunning = false
                return nil
            }
            return state.next.removeFirst()
        }
        covered.forEach { $0.resume(returning: .covered) }
        lead?.resume(returning: .lead)
    }
}
