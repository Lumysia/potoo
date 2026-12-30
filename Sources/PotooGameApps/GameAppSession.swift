import Foundation
import PotooInterface
import PotooKeeping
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
    private let game: any RunningGame
    private let home: any GameAppHome
    private let live: Set<SettingID>
    private let room: (any GameAppRoom)?
    private let modsLeftOut: [WorkshopEntryID]
    private let told = ReplayLog<EngineEvent>()
    private let state: Mutex<State>

    init(_ facts: SessionFacts, folder: SessionFolder, game: any RunningGame, home: any GameAppHome, live: Set<SettingID>, room: (any GameAppRoom)? = nil, modsLeftOut: [WorkshopEntryID] = []) {
        id = facts.session
        title = facts.title
        self.facts = facts
        self.folder = folder
        self.game = game
        self.home = home
        self.live = live
        self.room = room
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
        room?.end()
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

    func overlayRequests() -> AsyncStream<Void> { game.overlayRequests() }

    func lan() async -> (any LANPort)? { room?.port }

    func liveSettings() async -> Set<SettingID> { told.isFinished ? [] : live }

    func valueSearch() async -> (any ValueSearch)? { nil }

    func checkSharing() async throws(Reason) {
        guard !told.isFinished else { throw Reason.sessionEnded }
        try await game.checkSharing()
    }

    func share(with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason) {
        guard tap == nil || !told.isFinished else { throw Reason.sessionEnded }
        try await game.share(with: tap, at: size)
    }

    func modsNotStarted() async -> [WorkshopEntryID] { modsLeftOut }

    func send(_ command: EngineCommand) async throws(Reason) {
        guard !told.isFinished, game.isRunning() else { throw Reason.sessionEnded }
        switch command {
        case .stop:
            folder.markStopping()
            await game.stop(asking: home.quitsWhenAsked)
        case .overlay(let state):
            await game.overlay(state)
        case .leaveSound(let isLeft):
            await game.leaveSound(isLeft)
        case .bringForward:
            guard await game.bringForward() else { throw Reason.unsupported.with(["command": "bring-forward"]) }
        case .guest(let number, let pad):
            try await game.guest(number, holds: pad)
        case .setting(let setting, let value):
            try home.change(setting, to: value)
        default:
            throw Reason.unsupported.with(["command": "engine"])
        }
    }
}
