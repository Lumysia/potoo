import Foundation
import PotooInterface
import Synchronization

protocol GameControl: Sendable {
    var processID: Int32? { get }
    func stop()
    func holdInput(_ hold: Bool)
}

protocol GameStarter: Sendable {
    var endsWithEndLine: Bool { get }
    func start(_ layout: GameLayout, environment: [String: String], alive: FileHandle, exited: @escaping @Sendable (ExitRecord) -> Void) async throws(Reason) -> any GameControl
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

    init(id: SessionID, base: Int) {
        self.id = id
        state.withLock { $0.history = SessionHistory(base: base) }
    }

    var history: SessionHistory {
        state.withLock { $0.history }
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
        let (control, finished) = state.withLock { ($0.control, $0.finished) }
        guard let control else { throw Reason.sessionEnded }
        if case .stop = command {
            control.stop()
            return
        }
        guard !finished else { throw Reason.sessionEnded }
        switch command {
        case .stop:
            control.stop()
        case .overlay(let capturesInput):
            control.holdInput(capturesInput)
        case .packet, .seats:
            throw Reason.unsupported.with(["command": "online"])
        }
    }

    @discardableResult
    func take(_ lines: [SessionLine]) -> Bool {
        state.withLock { state in
            let ended = state.history.end != nil
            for line in lines {
                guard let event = state.history.take(line) else { continue }
                if case .saveCommitted = event {} else { state.lifecycle.append(event) }
                for subscriber in state.subscribers.values { subscriber.yield(event) }
            }
            return !ended && state.history.end != nil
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
