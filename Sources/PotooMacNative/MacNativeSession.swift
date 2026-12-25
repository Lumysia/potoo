#if os(macOS) || os(Linux)
import Foundation
import PotooInterface
import PotooNxnative

struct SessionPace: Sendable {
    var look: Duration = .seconds(1)
    var quiet: TimeInterval = 3
    var beat: TimeInterval = 60
    /// Not every game's log names its first frame; one that has run this long shows something.
    var shown: TimeInterval = 180
}

/// The engine tells nothing about a running game, so its log and its save folder are watched.
actor MacNativeSession: EngineSession {
    private static let log = Log("macnative")

    private struct Watched {
        var save: PlayedSave
        var digest: Digest?
        var kept: SaveStamp?
        var seen: SaveStamp?
    }

    nonisolated let id: SessionID
    nonisolated let title: TitleID
    private nonisolated let told = ReplayLog<EngineEvent>()
    private let folder: SessionFolder
    private let facts: SessionFacts
    private let home: GameHome
    private let saves: any SharedSaves
    private let cloud: SaveCloudPlace?
    private let pace: SessionPace
    private var history: SessionHistory
    private var watched: [Watched]
    private var frame = FirstFrame()
    private var game: PlayedGame?
    private var watching: Task<Void, Never>?
    private var beaten: Date?
    private var isStopping = false
    private var isEnded = false

    init(_ facts: SessionFacts, folder: SessionFolder, home: GameHome, played: [PlayedSave], saves: any SharedSaves, cloud: SaveCloudPlace?, pace: SessionPace) {
        self.id = facts.session
        self.title = facts.title
        self.facts = facts
        self.folder = folder
        self.home = home
        self.saves = saves
        self.cloud = cloud
        self.pace = pace
        var history = SessionHistory(base: facts.commitBase)
        for line in folder.readLines() {
            if let event = history.take(line) { told.append(event) }
        }
        self.history = history
        watched = played.map { save in
            Watched(save: save, digest: history.commits.last { $0.part == save.part }?.digest ?? save.start)
        }
    }

    func play(_ game: PlayedGame) {
        self.game = game
        if history.started == nil {
            for index in watched.indices { watched[index].kept = SaveStamp(live(watched[index].save)) }
            record(SessionLine(event: .start, time: Date(), pid: game.pid))
        }
        watching = Task { [weak self, look = pace.look] in
            while await self?.look() == true { try? await Task.sleep(for: look) }
        }
    }

    private func look() async -> Bool {
        guard !isEnded else { return false }
        let now = Date()
        if now.timeIntervalSince(beaten ?? .distantPast) >= pace.beat {
            folder.beat(now)
            beaten = now
        }
        if history.playable == nil, let started = history.started, frame.isShown(in: home.gameLogs) || now.timeIntervalSince(started) >= pace.shown {
            record(SessionLine(event: .frame, time: now))
        }
        guard history.playable != nil else { return true }
        for index in watched.indices {
            let stamp = SaveStamp(live(watched[index].save))
            guard stamp != watched[index].kept else { continue }
            defer { watched[index].seen = stamp }
            guard stamp == watched[index].seen, now.timeIntervalSince(stamp.latest ?? now) >= pace.quiet else { continue }
            await keep(index, stamp)
        }
        return !isEnded
    }

    /// The last save is taken before the session says it ended. One the game was still writing when
    /// it failed is left where it is, and the save before it stays the current one.
    func finish(_ exit: ExitRecord?) async {
        guard !isEnded else { return }
        isEnded = true
        watching?.cancel()
        await watching?.value
        let exit = exit ?? game.flatMap { ExitLedger.exit(of: $0.pid, in: home.exits) } ?? folder.readProcessID().flatMap { ExitLedger.exit(of: $0, in: home.exits) }
        if history.playable == nil, frame.isShown(in: home.gameLogs) { record(SessionLine(event: .frame, time: exit?.at ?? Date())) }
        if isStopping { record(SessionLine(event: .end, time: exit?.at ?? Date(), outcome: "quit")) }
        let outcome = history.outcome(exit: exit) ?? .killed
        if history.playable != nil {
            for index in watched.indices {
                let stamp = SaveStamp(live(watched[index].save))
                guard stamp != watched[index].kept else { continue }
                if outcome != .exited, let exit, let latest = stamp.latest, exit.at.timeIntervalSince(latest) < pace.quiet { continue }
                await keep(index, stamp)
            }
        }
        if let exit { folder.write(exit) }
        _ = FileManager.default.createFile(atPath: folder.closed.path, contents: nil)
        told.append(.ended(outcome, history.ended(exit: exit) ?? Date()))
        told.finish()
    }

    private func keep(_ index: Int, _ stamp: SaveStamp) async {
        guard !stamp.isEmpty else { return }
        let entry = watched[index], part = entry.save.part
        let number = history.lastCommitNumber - history.base + 1
        let name = "\(part.rawValue)-\(number)", copy = folder.snapshots.appendingPathComponent(name, isDirectory: true)
        let folder = folder, live = live(entry.save), saves = saves
        do throws(Reason) {
            try await offThePool { () throws(Reason) in
                try? FileManager.default.removeItem(at: copy)
                try folder.copy(live, of: part, into: copy)
            }
            guard SaveStamp(live) == stamp, var digest = try await saves.digest(ofSave: SaveCopy.save(in: copy)), digest != entry.digest else {
                try? FileManager.default.removeItem(at: copy)
                if SaveStamp(live) == stamp { watched[index].kept = stamp }
                return
            }
            let stored = try await saves.saveReport(of: title, part: part, cloud: nil).local?.digest
            if stored == entry.digest {
                digest = try await saves.restoreSave(of: title, part: part, from: copy).digest
            } else if stored != digest {
                Self.log.problem("save title=\(title.rawValue) part=\(part.rawValue) kept=snapshot reason=store-changed")
            }
            try await saves.recordCommit(history.base + number, of: title)
            record(SessionLine(event: .snapshot, time: stamp.latest ?? Date(), user: part.rawValue, commitNumber: number, hash: digest.rawValue, snapshot: name))
            watched[index].kept = stamp
            watched[index].digest = digest
        } catch {
            Self.log.problem("save title=\(title.rawValue) part=\(part.rawValue) reason=\(error.logged)")
            return
        }
        guard entry.save.isSent, let cloud else { return }
        do throws(Reason) {
            _ = try await saves.sendSave(of: title, part: part, cloud: cloud)
        } catch {
            Self.log.problem("send title=\(title.rawValue) part=\(part.rawValue) reason=\(error.logged)")
        }
    }

    private func live(_ save: PlayedSave) -> URL {
        home.saves.appendingPathComponent(save.folder, isDirectory: true)
    }

    private func record(_ line: SessionLine) {
        folder.append(line)
        if let event = history.take(line) { told.append(event) }
    }

    func evidence() -> SessionEvidence {
        history.evidence(facts, heartbeat: folder.readHeartbeat(), exit: folder.readExit())
    }

    func snapshot(of part: SavePart, commit: Int) -> URL? {
        history.snapshots[part]?[commit].map { folder.snapshots.appendingPathComponent($0, isDirectory: true) }
    }

    nonisolated func events() -> AsyncStream<EngineEvent> { told.stream() }

    nonisolated func overlayRequests() -> AsyncStream<Void> { AsyncStream { $0.finish() } }

    nonisolated func lan() async -> (any LANPort)? { nil }

    nonisolated func liveSettings() async -> Set<SettingID> { [] }

    nonisolated func valueSearch() async -> (any ValueSearch)? { nil }

    func send(_ command: EngineCommand) async throws(Reason) {
        guard let game, !isEnded else { throw Reason.sessionEnded }
        switch command {
        case .stop:
            isStopping = true
            await game.stop()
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
