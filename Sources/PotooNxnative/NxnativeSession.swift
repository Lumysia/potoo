import Foundation
import PotooInterface
import Synchronization

protocol GameControl: Sendable {
    var processID: Int32? { get }
    func stop()
    /// Puts the overlay over the game or takes it away; a game with no overlay of the app's own over it ignores this.
    func overlay(_ state: OverlayState) async
    /// Asks whether the running game takes `env` at once (`value` nil), or applies it; false when it can't.
    func live(_ env: String, value: String?) async -> Bool
    /// Saves a clean picture of the next frame; false when the game can't.
    func screenshot() async -> Bool
    /// Puts the amiibo dump at `path` on the game's reader; nil when the game can't.
    func scanAmiibo(_ path: String) async -> AmiiboScan?
}

enum AmiiboScan: Sendable {
    case placed
    case notADump
    case readerBusy
}

extension GameControl {
    func overlay(_ state: OverlayState) async {}
    func live(_ env: String, value: String?) async -> Bool { false }
    func screenshot() async -> Bool { false }
    func scanAmiibo(_ path: String) async -> AmiiboScan? { nil }
}

protocol GameStarter: Sendable {
    var endsWithEndLine: Bool { get }
    /// Starts the game; `overlayRequested` runs each time the player asks for the app's overlay from inside it.
    func start(_ layout: GameLayout, environment: [String: String], alive: FileHandle, overlayRequested: @escaping @Sendable () -> Void, exited: @escaping @Sendable (ExitRecord) -> Void) async throws(Reason) -> any GameControl
}

/// A session's place in a room: the relay that is its virtual LAN, and the friend list file
/// the game reads, kept to the latest seat table.
final class SessionRoom: Sendable {
    let relay: VlanRelay
    private let friends: URL
    private let online: Mutex<OnlineParameters>

    private init(relay: VlanRelay, friends: URL, online: OnlineParameters) {
        self.relay = relay
        self.friends = friends
        self.online = Mutex(online)
    }

    static func start(_ online: OnlineParameters, friends: URL) throws(Reason) -> SessionRoom {
        try RoomFriends.write(online, to: friends)
        return SessionRoom(relay: try VlanRelay.start(online.lan), friends: friends, online: online)
    }

    func seat(_ table: SeatTable) throws(Reason) {
        let online = online.withLock { online in
            online.seats = table
            return online
        }
        try RoomFriends.write(online, to: friends)
    }
}

final class NxnativeSession: EngineSession {
    private struct State {
        var history = SessionHistory()
        var control: (any GameControl)?
        var settings = LauncherSettings(rows: [])
    }

    let id: SessionID
    private let state = Mutex(State())
    private let log = ReplayLog<EngineEvent>()
    private let overlayHub = EventHub<Void>()
    private let room: SessionRoom?

    init(id: SessionID, base: Int, room: SessionRoom? = nil) {
        self.id = id
        self.room = room
        state.withLock { $0.history = SessionHistory(base: base) }
    }

    func leaveRoom() {
        room?.relay.stop()
    }

    var history: SessionHistory {
        state.withLock { $0.history }
    }

    func attach(_ control: any GameControl, settings: LauncherSettings = LauncherSettings(rows: [])) {
        state.withLock {
            $0.control = control
            $0.settings = settings
        }
    }

    func events() -> AsyncStream<EngineEvent> {
        log.stream()
    }

    func overlayRequests() -> AsyncStream<Void> {
        overlayHub.subscribe()
    }

    func requestOverlay() {
        guard !log.isFinished else { return }
        overlayHub.send(())
    }

    func send(_ command: EngineCommand) async throws(Reason) {
        let (control, settings) = state.withLock { ($0.control, $0.settings) }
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
        case .overlay(let overlay):
            await control.overlay(overlay)
        case .screenshot:
            guard await control.screenshot() else { throw Reason.unsupported.with(["command": "screenshot"]) }
        case .scanAmiibo(let file):
            switch await control.scanAmiibo(file.path) {
            case .placed: break
            case .notADump: throw Reason.malformed.with(["amiibo": file.lastPathComponent])
            case .readerBusy: throw Reason.busy
            case nil: throw Reason.unsupported.with(["command": "scan-amiibo"])
            }
        case .seats(let table):
            guard let room else { throw Reason.unsupported.with(["command": "seats"]) }
            try room.seat(table)
        case .setting(let setting, let value):
            guard let env = settings.env(of: setting), await control.live(env, value: nil) else {
                throw Reason.unsupported.with(["setting": setting.rawValue])
            }
            guard let text = settings.text(value, of: env) else { throw Reason.malformed.with(["setting": setting.rawValue]) }
            guard await control.live(env, value: text) else { throw Reason.unsupported.with(["setting": setting.rawValue]) }
        }
    }

    func lan() async -> (any LANPort)? {
        room?.relay
    }

    func liveSettings() async -> Set<SettingID> {
        let (control, settings) = state.withLock { ($0.control, $0.settings) }
        guard let control, !log.isFinished else { return [] }
        var live: Set<SettingID> = []
        for row in settings.rows where await control.live(row.env, value: nil) {
            live.insert(LauncherSettings.id(of: row.env))
        }
        return live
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
