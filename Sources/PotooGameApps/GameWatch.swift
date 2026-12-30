import Foundation
import PotooInterface
import PotooKeeping

/// Follows a game from its first frame to its last save: what it saves goes to the store, and what happened into its session's folder.
actor GameWatch: GameFollower {
    private struct Watched {
        var save: PlayedSave
        var digest: Digest?
        var kept: FolderStamp?
        var seen: FolderStamp?
    }

    private static let busyTries = 50
    private static let settling: Duration = .seconds(15)

    private let folder: SessionFolder
    private let facts: SessionFacts
    private let log: Log
    private let home: any GameAppHome
    private let saves: any SharedSaves
    private let pace: SessionPace
    private let cheats: URL?
    private var cheatsLaid: FolderStamp?
    private var history: SessionHistory
    private var watched: [Watched]
    private var frame: LogMark
    private var game: (any RunningGame)?
    private var watching: Task<Void, Never>?
    private var isEnded = false

    init(_ facts: SessionFacts, engine: EngineID, folder: SessionFolder, home: any GameAppHome, record: PlayRecord, saves: any SharedSaves, pace: SessionPace) {
        self.facts = facts
        self.folder = folder
        self.home = home
        log = Log(engine.rawValue)
        frame = LogMark(home.firstFrame)
        self.saves = saves
        self.pace = pace
        cheats = record.cheats
        let history = SessionHistory(folder.readLines(), base: facts.commitBase)
        self.history = history
        watched = record.saves.map { save in
            Watched(save: save, digest: history.commits.last { $0.part == save.part }?.digest ?? save.start, kept: history.started == nil ? FolderStamp(home.live(save)) : nil)
        }
    }

    func play(_ game: any RunningGame) {
        self.game = game
        if history.started == nil {
            record(SessionLine(event: .start, time: Date(), pid: game.pid))
        }
        watching = Task { [weak self, look = pace.look] in
            while await self?.look() == true { try? await Task.sleep(for: look) }
        }
    }

    func settle() async {
        let end = ContinuousClock.now + Self.settling
        while !isEnded, history.playable != nil, !isSettled, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(100)) }
    }

    private var isSettled: Bool {
        watched.allSatisfy { entry in
            let stamp = FolderStamp(home.live(entry.save))
            return stamp.isEmpty || stamp == entry.kept
        }
    }

    private func look() async -> Bool {
        guard !isEnded else { return false }
        let now = Date()
        followCheats()
        if history.playable == nil, let refused = home.refusedSave() {
            log.problem("save title=\(title.rawValue) reason=refused file=\(refused)")
            record(SessionLine(event: .end, time: now, outcome: "save_refused"))
            await game?.stop(asking: false)
            return false
        }
        if history.playable == nil, let started = history.started, frame.isShown(in: home.logs) || now.timeIntervalSince(started) >= pace.assumedShown {
            record(SessionLine(event: .frame, time: now))
        }
        guard history.playable != nil else { return true }
        for index in watched.indices {
            let stamp = FolderStamp(home.live(watched[index].save))
            guard stamp != watched[index].kept else { continue }
            defer { watched[index].seen = stamp }
            guard stamp == watched[index].seen, now.timeIntervalSince(stamp.latest ?? now) >= pace.quiet else { continue }
            guard game?.isRunning() == true else { return !isEnded }
            await keep(index, stamp)
        }
        return !isEnded
    }

    private func followCheats() {
        guard let cheats else { return }
        let stamp = FolderStamp(cheats)
        guard stamp != cheatsLaid else { return }
        cheatsLaid = stamp
        do throws(Reason) {
            try home.lay(cheats: cheats, of: facts.gameBuild)
        } catch {
            log.problem("cheats title=\(title.rawValue) reason=\(error.logged)")
        }
    }

    func finish(_ exit: ExitRecord?, seen: Date?) async {
        guard !isEnded else { return }
        isEnded = true
        watching?.cancel()
        await watching?.value
        let exit = exit ?? (game?.pid ?? folder.readProcessID()).flatMap(home.exit)
        if history.playable == nil, frame.isShown(in: home.logs) { record(SessionLine(event: .frame, time: exit?.at ?? Date())) }
        if history.playable == nil, home.refusesMod() { record(SessionLine(event: .end, time: exit?.at ?? Date(), outcome: SessionLine.modRefused)) }
        if folder.isStopping { record(SessionLine(event: .end, time: exit?.at ?? Date(), outcome: "quit")) }
        let outcome = history.outcome(exit: exit) ?? .killed, ended = exit?.at ?? seen
        if history.playable != nil {
            for index in watched.indices {
                let live = home.live(watched[index].save), stamp = FolderStamp(live)
                if live == nil { log.problem("save title=\(title.rawValue) part=\(watched[index].save.part.rawValue) reason=no-folder") }
                guard stamp != watched[index].kept else { continue }
                if outcome != .exited, !home.keepsSavesWhole, let ended, let latest = stamp.latest, ended.timeIntervalSince(latest) < pace.quiet { continue }
                await keep(index, stamp)
            }
        }
        if let exit { folder.write(exit) }
        _ = FileManager.default.createFile(atPath: folder.closed.path, contents: nil)
    }

    private func keep(_ index: Int, _ stamp: FolderStamp) async {
        guard !stamp.isEmpty else { return }
        let entry = watched[index], part = entry.save.part
        let number = history.lastCommitNumber - history.base + 1
        let name = "\(part.rawValue)-\(number)", copy = folder.snapshots.appendingPathComponent(name, isDirectory: true)
        guard let live = home.live(entry.save) else { return }
        let folder = folder, saves = saves
        do throws(Reason) {
            try await offThePool { () throws(Reason) in
                try? FileManager.default.removeItem(at: copy)
                try folder.copy(live, of: part, into: copy)
            }
            guard FolderStamp(live) == stamp, var digest = try await saves.digest(ofSave: SaveCopy.save(in: copy)), digest != entry.digest else {
                try? FileManager.default.removeItem(at: copy)
                if FolderStamp(live) == stamp { watched[index].kept = stamp }
                return
            }
            let stored = try await saves.saveReport(of: title, part: part, cloud: nil).local?.digest
            if stored == entry.digest {
                digest = try await onceFree { () async throws(Reason) in try await saves.restoreSave(of: title, part: part, from: copy).digest }
            } else if stored != digest {
                log.problem("save title=\(title.rawValue) part=\(part.rawValue) kept=snapshot reason=store-changed")
            }
            try await saves.recordCommit(history.base + number, of: title)
            record(SessionLine(event: .snapshot, time: stamp.latest ?? Date(), user: part.rawValue, commitNumber: number, hash: digest.rawValue, snapshot: name))
            watched[index].kept = stamp
            watched[index].digest = digest
        } catch {
            log.problem("save title=\(title.rawValue) part=\(part.rawValue) reason=\(error.logged)")
            return
        }
    }

    /// The app may be reading the same save at this moment.
    private func onceFree<T: Sendable>(_ work: () async throws(Reason) -> T) async throws(Reason) -> T {
        for _ in 1..<Self.busyTries {
            do throws(Reason) {
                return try await work()
            } catch {
                guard error.code == Reason.busy.code else { throw error }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        return try await work()
    }

    private var title: TitleID { facts.title }

    private func record(_ line: SessionLine) {
        folder.append(line)
        _ = history.take(line)
    }

    func evidence() -> SessionEvidence {
        history.evidence(facts, heartbeat: folder.readHeartbeat(), exit: folder.readExit())
    }
}
