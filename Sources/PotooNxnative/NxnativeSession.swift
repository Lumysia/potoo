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
        var control: (any GameControl)?
    }

    let id: SessionID
    private let state = Mutex(State())
    private let log = ReplayLog<EngineEvent> { event in
        if case .packet = event { false } else { true }
    }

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
        log.stream()
    }

    func send(_ command: EngineCommand) async throws(Reason) {
        let control = state.withLock { $0.control }
        let finished = log.isFinished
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
        case .setting(let setting, _):
            throw Reason.unsupported.with(["setting": setting.rawValue])
        }
    }

    func liveSettings() async -> Set<SettingID> {
        []
    }

    @discardableResult
    func take(_ lines: [SessionLine]) -> Bool {
        state.withLock { state in
            let ended = state.history.end != nil
            for line in lines {
                guard let event = state.history.take(line) else { continue }
                log.append(event)
            }
            return !ended && state.history.end != nil
        }
    }

    func finish(exit: ExitRecord?, at now: Date, recovering snapshots: URL, hash: (URL) -> String?) {
        state.withLock { state in
            guard !log.isFinished else { return }
            for commit in state.history.recover(in: snapshots, hash: hash) { log.append(.saveCommitted(commit)) }
            log.append(.ended(state.history.outcome(exit: exit) ?? .killed, state.history.ended(exit: exit) ?? now))
            log.finish()
        }
    }
}
