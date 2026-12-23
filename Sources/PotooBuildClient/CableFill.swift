import BurrowCore
import Foundation
import PotooInterface
import Synchronization

/// While a Mac on the cable writes a chunk into its download folder, the cable is the chunk's only
/// source: the fetch pauses, and what the cable wrote is fed to it once the cable reaches the end,
/// or has written nothing for `quiet` (unplugged, or the Mac asleep). The fetch then takes those
/// blocks and asks its sources only for the rest; when the cable writes again, it pauses again.
/// Every step runs in `run`'s one loop, so a pause for a new write never lands between a feed and
/// its resume.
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
    private let quiet: @Sendable () async -> Void
    private let share: CableShare
    private let note: @Sendable (String) -> Void
    private let report: @Sendable (TransferProgress) -> Void
    private var pausedAt: TransferProgress?
    private var lastSize: Int64?
    private var isQuiet = false
    private var settled = false
    private var quietWatch: Task<Void, Never>?
    private let wakes: AsyncStream<Void>
    private let wake: AsyncStream<Void>.Continuation

    /// `locations` are where the fetch finds the two files `files` names in its download folder;
    /// `quiet` returns once the cable has had its time to write again.
    init(job: any FileFetch, files: (part: URL, whole: URL), locations: (part: FileLocation, whole: FileLocation), quiet: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: CableFill.quiet) }, share: CableShare, note: @escaping @Sendable (String) -> Void = { _ in }, report: @escaping @Sendable (TransferProgress) -> Void) {
        self.job = job
        (part, whole) = files
        (partLocation, wholeLocation) = locations
        self.quiet = quiet
        self.share = share
        self.note = note
        self.report = report
        (wakes, wake) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Follows the download folder until the cable has written the whole chunk or `changes` ends.
    func run(_ changes: AsyncStream<Void>) async {
        async let _: Void = forward(changes)
        await look()
        var wakes = wakes.makeAsyncIterator()
        while !settled, await wakes.next() != nil {
            await look()
        }
        quietWatch?.cancel()
    }

    private nonisolated func forward(_ changes: AsyncStream<Void>) async {
        for await _ in changes { wake.yield() }
        wake.finish()
    }

    private func look() async {
        if FileManager.default.fileExists(atPath: whole.path) {
            settled = true
            note("cable-whole")
            await job.feed(from: wholeLocation)
            await resume()
        } else if let size = Self.size(of: part), size != lastSize {
            lastSize = size
            await pause(at: size)
            watchQuiet()
        } else if isQuiet, pausedAt != nil {
            note("cable-quiet cable=\(lastSize ?? 0)")
            await job.feed(from: partLocation)
            await resume()
        }
    }

    private func pause(at size: Int64) async {
        let paused = pausedAt ?? share.latest
        if pausedAt == nil {
            pausedAt = paused
            share.cabled = true
            note("cable-started held=\(paused.heldFromStart) cable=\(size)")
            await job.pause()
        }
        report(Self.progress(paused, cable: size))
    }

    private func resume() async {
        guard pausedAt != nil else { return }
        pausedAt = nil
        share.cabled = false
        await job.resume()
    }

    private func watchQuiet() {
        quietWatch?.cancel()
        isQuiet = false
        quietWatch = Task { [weak self, quiet] in
            await quiet()
            await self?.wentQuiet()
        }
    }

    private func wentQuiet() {
        guard !Task.isCancelled else { return }
        isQuiet = true
        wake.yield()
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
