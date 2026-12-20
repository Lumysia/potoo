import BurrowCore
import Foundation
import PotooInterface
import Synchronization

/// While a Mac on the cable writes a chunk into its download folder, the cable is the chunk's only
/// source: the fetch pauses, and what the cable wrote is fed to it once the cable reaches the end,
/// or has written nothing for `quiet` (unplugged, or the Mac asleep). The fetch then takes those
/// blocks and asks its sources only for the rest; when the cable writes again, it pauses again.
actor CableFill {
    static let quiet = Duration.seconds(30)

    static func files(in folder: URL) -> (part: URL, whole: URL) {
        (folder.appending(path: CableWantList.partName), folder.appending(path: CableWantList.wholeName))
    }

    private let job: any FileFetch
    private let part: URL
    private let whole: URL
    private let partLocation: FileLocation
    private let wholeLocation: FileLocation
    private let quiet: Duration
    private let share: CableShare
    private let note: @Sendable (String) -> Void
    private let report: @Sendable (TransferProgress) -> Void
    private var pausedAt: TransferProgress?
    private var lastSize: Int64?
    private var lastWrite = ContinuousClock.now
    private var settled = false
    private var quietWatch: Task<Void, Never>?

    /// `locations` are where the fetch finds the two files `files` names in its download folder.
    init(job: any FileFetch, files: (part: URL, whole: URL), locations: (part: FileLocation, whole: FileLocation), quiet: Duration = CableFill.quiet, share: CableShare, note: @escaping @Sendable (String) -> Void = { _ in }, report: @escaping @Sendable (TransferProgress) -> Void) {
        self.job = job
        (part, whole) = files
        (partLocation, wholeLocation) = locations
        self.quiet = quiet
        self.share = share
        self.note = note
        self.report = report
    }

    /// Follows the download folder until the cable has written the whole chunk or `changes` ends.
    func run(_ changes: AsyncStream<Void>) async {
        await look()
        var changes = changes.makeAsyncIterator()
        while !settled, await changes.next() != nil {
            await look()
        }
        quietWatch?.cancel()
    }

    private func look() async {
        guard !settled else { return }
        if FileManager.default.fileExists(atPath: whole.path) {
            settled = true
            quietWatch?.cancel()
            note("cable-whole")
            await job.feed(from: wholeLocation)
            if pausedAt != nil {
                pausedAt = nil
                share.cabled = false
                await job.resume()
            }
            return
        }
        guard let size = Self.size(of: part), size != lastSize else { return }
        lastSize = size
        lastWrite = .now
        if pausedAt == nil {
            pausedAt = share.latest
            share.cabled = true
            note("cable-started held=\(pausedAt?.heldFromStart ?? 0) cable=\(size)")
            await job.pause()
            watchQuiet()
        }
        if let pausedAt { report(Self.progress(pausedAt, cable: size)) }
    }

    private func watchQuiet() {
        quietWatch?.cancel()
        quietWatch = Task { [weak self] in
            while let wait = await self?.untilQuiet(), !Task.isCancelled {
                guard wait > .zero else {
                    await self?.wentQuiet()
                    return
                }
                try? await Task.sleep(for: wait)
            }
        }
    }

    private func untilQuiet() -> Duration? {
        pausedAt == nil ? nil : lastWrite + quiet - .now
    }

    private func wentQuiet() async {
        guard pausedAt != nil, !settled else { return }
        pausedAt = nil
        share.cabled = false
        note("cable-quiet cable=\(lastSize ?? 0)")
        await job.feed(from: partLocation)
        await job.resume()
    }

    /// What the device holds while the cable writes: the cable starts where the fetch held every
    /// byte from the start, so the two together hold the cable file's length from the start.
    static func progress(_ paused: TransferProgress, cable size: Int64) -> TransferProgress {
        var progress = paused
        progress.downloaded = min(max(paused.downloaded, size - paused.reused), paused.toDownload)
        progress.heldFromStart = max(paused.heldFromStart, size)
        progress.waiting = nil
        return progress
    }

    private static func size(of file: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size].flatMap { ($0 as? NSNumber)?.int64Value }
    }
}

/// A fetch's latest progress from its sources, and whether the cable has the chunk now, in which
/// case the cable's progress is what the player sees.
final class CableShare: Sendable {
    private let state: Mutex<(latest: TransferProgress, cabled: Bool)>

    init(_ start: TransferProgress) {
        state = Mutex((start, false))
    }

    var latest: TransferProgress {
        state.withLock { $0.latest }
    }

    var cabled: Bool {
        get { state.withLock { $0.cabled } }
        set { state.withLock { $0.cabled = newValue } }
    }

    /// Keeps `progress` from the sources and says whether to show it.
    func fromSources(_ progress: TransferProgress) -> Bool {
        state.withLock { state in
            state.latest = progress
            return !state.cabled
        }
    }
}
