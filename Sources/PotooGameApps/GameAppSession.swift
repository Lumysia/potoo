#if os(macOS) || os(Linux)
import Foundation
import PotooInterface
import PotooNxnative
import Synchronization

/// A game app's session as the app sees it: told from the session's folder, which its keeper writes.
final class GameAppSession: EngineSession {
    private struct State {
        var history: SessionHistory
        var tail: EventsTail?
    }

    let id: SessionID
    let title: TitleID
    let folder: SessionFolder
    private let facts: SessionFacts
    private let game: PlayedGame
    private let quitsWhenAsked: Bool
    private let modsLeftOut: [WorkshopEntryID]
    private let told = ReplayLog<EngineEvent>()
    private let state: Mutex<State>

    init(_ facts: SessionFacts, folder: SessionFolder, pid: Int32, quitsWhenAsked: Bool, modsLeftOut: [WorkshopEntryID] = []) {
        id = facts.session
        title = facts.title
        self.facts = facts
        self.folder = folder
        let alive = AliveLock(file: folder.alive)
        game = PlayedGame(pid: pid) { alive.isHeld }
        self.quitsWhenAsked = quitsWhenAsked
        self.modsLeftOut = modsLeftOut
        state = Mutex(State(history: SessionHistory(base: facts.commitBase)))
        let tail = EventsTail(folder.events) { [weak self] in self?.take($0) }
        state.withLock { $0.tail = tail }
        tail.start()
        tail.drain()
    }

    private func take(_ lines: [SessionLine]) {
        state.withLock { state in
            for line in lines {
                if let event = state.history.take(line) { told.append(event) }
            }
        }
    }

    func finish() {
        guard !told.isFinished, let tail = state.withLock({ $0.tail }) else { return }
        tail.drain()
        tail.stop()
        let exit = folder.readExit(), history = state.withLock { $0.history }
        told.append(.ended(history.outcome(exit: exit) ?? .killed, history.ended(exit: exit) ?? Date()))
        told.finish()
    }

    func evidence() -> SessionEvidence {
        state.withLock { $0.history }.evidence(facts, heartbeat: folder.readHeartbeat(), exit: folder.readExit())
    }

    func events() -> AsyncStream<EngineEvent> { told.stream() }

    func overlayRequests() -> AsyncStream<Void> { AsyncStream { $0.finish() } }

    func lan() async -> (any LANPort)? { nil }

    func liveSettings() async -> Set<SettingID> { [] }

    func valueSearch() async -> (any ValueSearch)? { nil }

    func modsNotStarted() async -> [WorkshopEntryID] { modsLeftOut }

    func send(_ command: EngineCommand) async throws(Reason) {
        guard !told.isFinished, game.isRunning() else { throw Reason.sessionEnded }
        switch command {
        case .stop:
            folder.markStopping()
            await game.stop(asking: quitsWhenAsked)
        case .overlay:
            break
        case .bringForward:
            guard await GameProcess.bringForward(game.pid) else { throw Reason.unsupported.with(["command": "bring-forward"]) }
        default:
            throw Reason.unsupported.with(["command": "engine"])
        }
    }
}
#endif
