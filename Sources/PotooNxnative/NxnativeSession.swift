import Foundation
import PotooInterface
import Synchronization

protocol GameControl: Sendable {
    func stop()
    func holdInput(_ hold: Bool)
}

protocol GameStarter: Sendable {
    func start(_ layout: GameLayout, environment: [String: String], alive: FileHandle, exited: @escaping @Sendable (ExitRecord) -> Void) throws(Reason) -> any GameControl
}

final class NxnativeSession: EngineSession {
    private struct State {
        var history = SessionHistory()
        var lifecycle: [EngineEvent] = []
        var finished = false
        var subscribers: [UUID: AsyncStream<EngineEvent>.Continuation] = [:]
        var control: (any GameControl)?
    }

    let id: SessionID
    private let state = Mutex(State())

    init(id: SessionID) {
        self.id = id
    }

    func attach(_ control: any GameControl) {
        state.withLock { $0.control = control }
    }

    func events() -> AsyncStream<EngineEvent> {
        let (stream, continuation) = AsyncStream<EngineEvent>.makeStream()
        let key = UUID()
        continuation.onTermination = { [weak self] _ in
            _ = self?.state.withLock { $0.subscribers.removeValue(forKey: key) }
        }
        let finished = state.withLock { state in
            for event in state.lifecycle { continuation.yield(event) }
            if !state.finished { state.subscribers[key] = continuation }
            return state.finished
        }
        if finished { continuation.finish() }
        return stream
    }

    func send(_ command: EngineCommand) async throws(Reason) {
        guard let control = state.withLock({ $0.finished ? nil : $0.control }) else { throw Reason.sessionEnded }
        switch command {
        case .stop:
            control.stop()
        case .overlay(let capturesInput):
            control.holdInput(capturesInput)
        case .packet, .seats:
            throw Reason.unsupported.with(["command": "online"])
        }
    }

    func latestSnapshot(of slot: UserSlot) -> String? {
        state.withLock { $0.history.snapshots[slot] }
    }

    func take(_ lines: [SessionLine]) {
        state.withLock { state in
            for line in lines {
                guard let event = state.history.take(line) else { continue }
                if case .saveCommitted = event {} else { state.lifecycle.append(event) }
                for subscriber in state.subscribers.values { subscriber.yield(event) }
            }
        }
    }

    func finish(exit: ExitRecord?, at now: Date) {
        let subscribers = state.withLock { state -> [AsyncStream<EngineEvent>.Continuation] in
            guard !state.finished else { return [] }
            let ended = EngineEvent.ended(state.history.outcome(exit: exit) ?? .killed, state.history.ended(exit: exit) ?? now)
            state.lifecycle.append(ended)
            state.finished = true
            defer { state.subscribers = [:] }
            return state.subscribers.values.map { subscriber in
                subscriber.yield(ended)
                return subscriber
            }
        }
        for subscriber in subscribers { subscriber.finish() }
    }
}
