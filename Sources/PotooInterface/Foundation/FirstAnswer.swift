import Synchronization

/// One wait that several things can end: an answer, a time limit, or the waiting task's cancel.
/// The first one counts and the others change nothing, so a late one can never end a later wait.
/// Each value is waited for once.
public final class FirstAnswer<Value: Sendable>: Sendable {
    public typealias Outcome = Result<Value, Reason>

    private struct State {
        var waiter: CheckedContinuation<Outcome, Never>?
        var outcome: Outcome?
    }

    private let state = Mutex(State())

    public init() {}

    /// Ends the wait with `outcome`; false when something else had ended it already, so whoever
    /// comes late can clean up what it brought.
    @discardableResult
    public func settle(_ outcome: Outcome) -> Bool {
        let (isFirst, waiter) = state.withLock { state -> (Bool, CheckedContinuation<Outcome, Never>?) in
            guard state.outcome == nil else { return (false, nil) }
            state.outcome = outcome
            defer { state.waiter = nil }
            return (true, state.waiter)
        }
        waiter?.resume(returning: outcome)
        return isFirst
    }

    /// What ended the wait: `late` once `limit` has passed, `.cancelled` when the task is cancelled.
    public func outcome(within limit: Duration, late: Reason) async -> Outcome {
        let timer = Task {
            guard (try? await Task.sleep(for: limit)) != nil else { return }
            settle(.failure(late))
        }
        defer { timer.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { start($0) }
        } onCancel: {
            settle(.failure(.cancelled))
        }
    }

    private func start(_ waiter: CheckedContinuation<Outcome, Never>) {
        let outcome = state.withLock { state in
            if state.outcome == nil { state.waiter = waiter }
            return state.outcome
        }
        if let outcome { waiter.resume(returning: outcome) }
    }
}
