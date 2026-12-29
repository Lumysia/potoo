import Foundation
import PotooInterface

/// Sends what a session saves to the player's other devices, each save after its entry in the history there. Like everyone else it is told by the session's folder, so it is the same for every engine.
package actor SessionSender {
    private enum Told: Sendable {
        case lines([SessionLine])
        case caughtUp(CheckedContinuation<Void, Never>)
    }

    private struct Waiting {
        var copy: URL
        var wasRefused = false
    }

    private let sends: SessionSends
    private let folder: SessionFolder
    private let facts: SessionFacts
    private let saves: any SharedSaves
    private let writer: any SaveHistoryWriter
    private let pace: SessionPace
    private let log = Log("send")
    private let turns = Turns<Everything>()
    private let tail: EventsTail
    private let heard: AsyncStream<Told>
    private let told: AsyncStream<Told>.Continuation
    private var reading: Task<Void, Never>?
    private var history: SessionHistory
    private var entries: [SaveLineageEntry]
    private var newest: [SavePart: String]
    private var unsent: [SavePart: Waiting]
    private var next: (at: Date, task: Task<Void, Never>)?
    private var tries = 0
    private var isEnding = false

    package init(_ sends: SessionSends, in folder: SessionFolder, _ facts: SessionFacts, saves: any SharedSaves, history: any SaveHistoryWriter, pace: SessionPace) {
        self.sends = sends
        self.folder = folder
        self.facts = facts
        self.saves = saves
        writer = history
        self.pace = pace
        (heard, told) = AsyncStream<Told>.makeStream()
        tail = EventsTail(folder.events) { [told] in told.yield(.lines($0)) }
        self.history = SessionHistory(base: facts.commitBase)
        entries = (sends.history?.waiting ?? []).filter { sends.parts.contains($0.part) }
        newest = sends.history?.entries ?? [:]
        unsent = Dictionary(uniqueKeysWithValues: sends.parts.map { ($0, Waiting(copy: folder.start(of: $0))) }).filter { FileManager.default.fileExists(atPath: $0.value.copy.path) }
    }

    package func start() {
        reading = Task { [heard] in
            for await told in heard {
                switch told {
                case .lines(let lines): take(lines)
                case .caughtUp(let waiting): waiting.resume()
                }
            }
        }
        tail.start()
    }

    /// Sends what is left at once, as nothing may run after this moment for a while.
    package func hurry(within limit: Duration = .seconds(20)) async {
        let end = ContinuousClock.now + limit
        await catchUp()
        while !history.withoutHash.isEmpty, ContinuousClock.now < end {
            try? await Task.sleep(for: .milliseconds(100))
            await catchUp()
        }
        guard !isEnding else { return }
        next?.task.cancel()
        await woken()
    }

    private func catchUp() async {
        tail.drain()
        await withCheckedContinuation { waiting in
            if case .terminated = told.yield(.caughtUp(waiting)) { waiting.resume() }
        }
    }

    /// Sends what is left once everything there is to tell is in the folder.
    package func finish() async {
        tail.drain()
        tail.stop()
        told.finish()
        await reading?.value
        isEnding = true
        next?.task.cancel()
        for commit in await recovered() { take(commit) }
        await send()
    }

    private func recovered() async -> [SaveCommit] {
        var hashes: [URL: String] = [:]
        for name in history.withoutHash {
            let save = SaveCopy.save(in: folder.snapshots.appendingPathComponent(name, isDirectory: true))
            hashes[save] = try? await saves.digest(ofSave: save)?.rawValue
        }
        return history.recover(in: folder.snapshots) { hashes[$0] }
    }

    private func take(_ lines: [SessionLine]) {
        for line in lines {
            switch history.take(line) {
            case .playable where !unsent.isEmpty: wake(at: line.time.addingTimeInterval(pace.quiet))
            case .saveCommitted(let commit): take(commit)
            default: break
            }
        }
    }

    private func take(_ commit: SaveCommit) {
        guard sends.parts.contains(commit.part), let name = history.snapshots[commit.part]?[commit.number] else { return }
        if let start = sends.history {
            let entry = SaveLineageEntry.played(commit, as: commit.part, after: newest[commit.part], of: facts.title, session: facts.session, gameBuild: facts.gameBuild, device: start.device, peer: start.peer)
            entries.append(entry)
            newest[commit.part] = entry.id
        }
        unsent[commit.part] = Waiting(copy: folder.snapshots.appendingPathComponent(name, isDirectory: true))
        tries = 0
        wake(at: commit.at.addingTimeInterval(pace.quiet))
    }

    /// A game often saves several times in a row, so a send waits a moment, but never longer because of a later save.
    private func wake(at time: Date) {
        guard history.playable != nil, !isEnding else { return }
        if let next, next.at <= time { return }
        next?.task.cancel()
        next = (time, Task {
            try? await Task.sleep(for: .seconds(max(0, time.timeIntervalSinceNow)))
            if !Task.isCancelled { await woken() }
        })
    }

    private func woken() async {
        next = nil
        await send()
        guard !unsent.isEmpty || !entries.isEmpty else { return }
        wake(at: Date().addingTimeInterval(pace.beat * Double(1 << min(tries, 10))))
        tries += 1
    }

    private func send() async {
        guard history.playable != nil else { return }
        await turns.take(.everything) {
            await writeEntries()
            for part in unsent.keys.sorted() where !entries.contains(where: { $0.part == part }) { await send(part) }
        }
    }

    private func writeEntries() async {
        var unreachable: Set<URL> = []
        while let device = sends.history?.device, let (entry, save) = nextEntry(without: unreachable) {
            do throws(Reason) {
                try await writer.append(entry, owner: save.owner, by: device, in: save.game)
                entries.removeAll { $0.id == entry.id }
            } catch {
                log.problem("history title=\(facts.title.rawValue) part=\(entry.part.rawValue) reason=\(error.logged)")
                unreachable.insert(save.game)
            }
        }
    }

    private func nextEntry(without unreachable: Set<URL>) -> (SaveLineageEntry, SaveCloudPlace.Save)? {
        for entry in entries {
            if let save = sends.cloud.saves[entry.part], !unreachable.contains(save.game) { return (entry, save) }
        }
        return nil
    }

    private func send(_ part: SavePart) async {
        guard let waiting = unsent[part] else { return }
        let name = "title=\(facts.title.rawValue) part=\(part.rawValue)"
        do throws(Reason) {
            if try await saves.sendCopy(waiting.copy, of: facts.title, part: part, cloud: sends.cloud) {
                log.note("save \(name)")
                if unsent[part]?.copy == waiting.copy { unsent[part] = nil }
            } else if !waiting.wasRefused {
                log.problem("save \(name) reason=not-taken")
                unsent[part]?.wasRefused = true
            }
        } catch {
            log.problem("save \(name) reason=\(error.logged)")
        }
    }
}
