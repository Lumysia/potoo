import BurrowCore
import Foundation
import PotooInterface
import Synchronization

extension RoomsModule {
    static let log = Log("rooms")

    /// Waits for Burrow to let this device into a room, up to `limit` or until the launch is
    /// cancelled. A room that lets it in after the wait ended is left at once.
    static func join(_ room: String, within limit: Duration, _ join: @escaping @Sendable () async throws(BurrowError) -> any JoinedRoom) async throws(Reason) -> any JoinedRoom {
        let started = ContinuousClock.now
        log.note("join room=\(room) phase=reaching limit-ms=\(limit.milliseconds)")
        let wait = JoinWait()
        Task {
            let result: Result<any JoinedRoom, Reason>
            do throws(BurrowError) {
                result = .success(try await join())
            } catch {
                result = .failure(Reason(error))
            }
            if !wait.settle(result), case .success(let late) = result {
                log.note("join room=\(room) phase=left-late ms=\((ContinuousClock.now - started).milliseconds)")
                await late.leave()
            }
        }
        let timer = Task {
            try? await Task.sleep(for: limit)
            wait.settle(.failure(.roomUnreachable))
        }
        defer { timer.cancel() }
        let outcome = await withTaskCancellationHandler {
            await withCheckedContinuation { wait.start($0) }
        } onCancel: {
            wait.settle(.failure(.cancelled))
        }
        let elapsed = (ContinuousClock.now - started).milliseconds
        switch outcome {
        case .success:
            log.note("join room=\(room) phase=joined ms=\(elapsed)")
        case .failure(let reason):
            log.problem("join room=\(room) phase=failed reason=\(reason.code) ms=\(elapsed)")
        }
        return try outcome.get()
    }
}

/// The first of a join's answer, its time limit and a cancel settles the wait.
final class JoinWait: Sendable {
    typealias Outcome = Result<any JoinedRoom, Reason>

    private let state = Mutex<(waiter: CheckedContinuation<Outcome, Never>?, outcome: Outcome?)>((nil, nil))

    func start(_ waiter: CheckedContinuation<Outcome, Never>) {
        let settled = state.withLock { state -> Outcome? in
            guard let outcome = state.outcome else {
                state.waiter = waiter
                return nil
            }
            return outcome
        }
        if let settled { waiter.resume(returning: settled) }
    }

    @discardableResult
    func settle(_ outcome: Outcome) -> Bool {
        let (first, waiter) = state.withLock { state -> (Bool, CheckedContinuation<Outcome, Never>?) in
            if state.outcome != nil { return (false, nil) }
            state.outcome = outcome
            defer { state.waiter = nil }
            return (true, state.waiter)
        }
        waiter?.resume(returning: outcome)
        return first
    }
}

extension RoomState.Kind {
    var logName: String {
        switch self {
        case .friends(.allFriends): "friends"
        case .friends(.inviteOnly): "invite-only"
        case .public: "public"
        }
    }
}
