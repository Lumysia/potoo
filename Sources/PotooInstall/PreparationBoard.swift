import Foundation
import PotooInterface
import Synchronization

/// What every preparation shows now, and the two streams that say so. A preparation belongs to
/// the request that started it: a report from any other request is stale and changes nothing, and
/// a repair or rollback shows its failure only where no request is under way. Reports go out in
/// the order they were made, since they are sent before the next one can be.
final class PreparationBoard: Sendable {
    fileprivate struct Entry {
        var owner: BuildRequestID?
        var preparation: InstallState.Preparation
        var download: DownloadProgress?
    }

    private let entries = Mutex<[TitleID: Entry]>([:])
    private let states = EventHub<TitleID>()
    private let moves = EventHub<InstallProgress>()

    func changes() -> AsyncStream<TitleID> { states.subscribe() }
    func progress() -> AsyncStream<InstallProgress> { moves.subscribe() }

    func finish() {
        states.finish()
        moves.finish()
    }

    subscript(title: TitleID) -> InstallState.Preparation? {
        entries.withLock { $0[title]?.preparation }
    }

    var titles: [TitleID] {
        entries.withLock { Array($0.keys) }
    }

    func changed(_ title: TitleID) {
        states.send(title)
    }

    func begin(_ title: TitleID, for request: BuildRequestID) {
        entries.withLock { put(Entry(owner: request, preparation: .building(nil)), for: title, in: &$0) }
    }

    func show(_ preparation: InstallState.Preparation, of title: TitleID, for request: BuildRequestID) {
        entries.withLock { entries in
            guard entries[title]?.owner == request else { return }
            put(Entry(owner: request, preparation: preparation), for: title, in: &entries)
        }
    }

    func fail(_ title: TitleID, _ reason: Reason) {
        entries.withLock { entries in
            guard entries[title]?.owner == nil else { return }
            put(Entry(preparation: .failed(reason)), for: title, in: &entries)
        }
    }

    func startDownload(of title: TitleID, for request: BuildRequestID, _ download: DownloadProgress, at now: Date) {
        entries.withLock { entries in
            guard entries[title]?.owner == request else { return }
            put(Entry(owner: request, preparation: .downloading(download.total(at: now)), download: download), for: title, in: &entries)
        }
    }

    /// Takes a chunk's progress for every download that waits for it.
    func moved(_ digest: Digest, _ progress: TransferProgress, at now: Date) {
        entries.withLock { entries in
            for (title, var entry) in entries where entry.download?.update(digest, progress, at: now) == true {
                entry.show(at: now)
                put(entry, for: title, in: &entries)
            }
        }
    }

    /// Has a download's rate fall or rise by itself, so one that went quiet shows it without
    /// waiting for the next report.
    func refreshRate(of title: TitleID, for request: BuildRequestID, at now: Date) {
        entries.withLock { entries in
            guard var entry = entries[title], entry.owner == request, entry.download != nil else { return }
            entry.show(at: now)
            put(entry, for: title, in: &entries)
        }
    }

    func end(_ title: TitleID, for request: BuildRequestID) {
        remove(title) { $0.owner == request }
    }

    /// Drops the failure of a repair or rollback, which no request owns.
    func dropFailure(of title: TitleID) {
        remove(title) { $0.owner == nil }
    }

    func clear(_ title: TitleID) {
        remove(title) { _ in true }
    }

    private func remove(_ title: TitleID, where matches: (Entry) -> Bool) {
        entries.withLock { entries in
            guard let entry = entries[title], matches(entry) else { return }
            entries[title] = nil
            states.send(title)
        }
    }

    private func put(_ entry: Entry, for title: TitleID, in entries: inout [TitleID: Entry]) {
        let last = entries.updateValue(entry, forKey: title)?.preparation
        guard entry.preparation != last else { return }
        moves.send(InstallProgress(title: title, preparation: entry.preparation))
        if last?.isSameStep(as: entry.preparation) != true { states.send(title) }
    }
}

private extension PreparationBoard.Entry {
    mutating func show(at now: Date) {
        if let download { preparation = .downloading(download.total(at: now)) }
    }
}
