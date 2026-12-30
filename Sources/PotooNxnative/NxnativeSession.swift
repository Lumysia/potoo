import Foundation
import PotooInterface
import PotooKeeping
import Synchronization

protocol GameControl: Sendable {
    var processID: Int32? { get }
    func stop()
    func overlay(_ state: OverlayState) async
    func live(_ env: String, value: String?) async -> Bool
    func screenshot() async -> Bool
    func scanAmiibo(_ path: String) async -> AmiiboScan?
    func command(_ line: String, patience: Duration) async -> String?
    /// A short word said many times a second, answered with one line.
    func tell(_ line: String) async -> String?
    func bringForward() async -> Bool
    func leaveSound(_ isLeft: Bool) async -> Bool
    func checkSharing() async throws(Reason)
    func share(with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason)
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
    func scanAmiibo(_ path: String) async -> AmiiboScan? {
        guard let request = GameLines.amiiboScan(path) else { return .notADump }
        return GameLines.amiiboScan(answer: await command(request))
    }
    func command(_ line: String, patience: Duration) async -> String? { nil }
    func tell(_ line: String) async -> String? { await command(line) }
    func command(_ line: String) async -> String? { await command(line, patience: ControlLine.patience) }
    func leaveSound(_ isLeft: Bool) async -> Bool { true }
    func checkSharing() async throws(Reason) { throw Reason.unsupported.with(["command": "share"]) }
    func share(with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason) { throw Reason.unsupported.with(["command": "share"]) }
    func bringForward() async -> Bool { await GameProcess.bringForward(processID) }
}

enum ControlLine {
    static let patience: Duration = .seconds(5)
    static let searchPatience: Duration = .seconds(120)
}

struct GameStart: Sendable {
    var layout: GameLayout
    var environment: [String: String]
    var folder: SessionFolder
    var sends: SessionSends?
    var pace: SessionPace
    /// For a game in this process: the player leaves the app, which may be suspended any moment. Returns once the saves are sent.
    var leaving: @Sendable () async -> Void
}

protocol GameStarter: Sendable {
    /// Then the game ends with its `end` line, and nobody but the runtime looks after its saves.
    var runsInThisProcess: Bool { get }
    func start(_ start: GameStart, overlayRequested: @escaping @Sendable () -> Void, ended: @escaping @Sendable () -> Void) async throws(Reason) -> any GameControl
}

final class NxnativeSession: EngineSession {
    private struct State {
        var history = SessionHistory()
        var control: (any GameControl)?
        var settings = LauncherSettings(rows: [])
        var leftOut: Set<String> = []
    }

    let id: SessionID
    private let state = Mutex(State())
    private let log = ReplayLog<EngineEvent>()
    private let overlayHub = EventHub<Void>()
    private let relay: VlanRelay?
    private let friends: SessionFriends?
    private let mods: ModStart

    init(id: SessionID, base: Int, relay: VlanRelay? = nil, friends: SessionFriends? = nil, mods: ModStart = ModStart(overlays: [])) {
        self.mods = mods
        self.id = id
        self.relay = relay
        self.friends = friends
        state.withLock { $0.history = SessionHistory(base: base) }
    }

    func modsNotStarted() async -> [WorkshopEntryID] {
        let leftOut = state.withLock { $0.leftOut }
        var silent = mods.notInBuild
        for plugin in mods.plugins where leftOut.contains(plugin.name) && !silent.contains(plugin.entry) {
            silent.append(plugin.entry)
        }
        return silent
    }

    func leaveRoom() {
        relay?.stop()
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
        case .bringForward:
            guard await control.bringForward() else { throw Reason.unsupported.with(["command": "bring-forward"]) }
        case .leaveSound(let isLeft):
            guard await control.leaveSound(isLeft) else { throw Reason.engineTooOldForCalls }
        case .guest(let number, let pad):
            guard let answer = await control.tell(GameLines.guest(number, holds: pad)) else { throw Reason.sessionEnded }
            if answer.hasPrefix("err unknown") { throw Reason.engineTooOldForGuests }
            _ = try GameLines.first(of: answer)
        case .cheatsChanged:
            guard await control.command("cheats reload")?.hasPrefix("ok") ?? false else { throw Reason.unsupported.with(["command": "cheats-changed"]) }
        case .seats(let table):
            guard let friends, try friends.seats(table) else { throw Reason.unsupported.with(["command": "seats"]) }
        case .friends(let list):
            guard let friends else { throw Reason.unsupported.with(["command": "friends"]) }
            try friends.friends(list)
        case .setting(let setting, let value):
            guard let env = settings.env(of: setting), await control.live(env, value: nil) else {
                throw Reason.unsupported.with(["setting": setting.rawValue])
            }
            guard let text = settings.text(value, of: env) else { throw Reason.malformed.with(["setting": setting.rawValue]) }
            guard await control.live(env, value: text) else { throw Reason.unsupported.with(["setting": setting.rawValue]) }
        }
    }

    func checkSharing() async throws(Reason) {
        guard let control = state.withLock({ $0.control }), !log.isFinished else { throw Reason.sessionEnded }
        try await control.checkSharing()
    }

    func share(with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason) {
        guard let control = state.withLock({ $0.control }), !log.isFinished else { throw Reason.sessionEnded }
        try await control.share(with: tap, at: size)
    }

    func lan() async -> (any LANPort)? {
        relay
    }

    func valueSearch() async -> (any ValueSearch)? {
        let control = state.withLock { $0.control }
        guard let control, !log.isFinished else { return nil }
        guard await GameValueSearch.isSpoken(by: { await control.command($0) }) else { return nil }
        return GameValueSearch { [log] line in log.isFinished ? nil : await control.command(line, patience: ControlLine.searchPatience) }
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
                if line.event == .codePlugin, line.state == "left_out", let name = line.name {
                    state.leftOut.insert(name)
                }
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
