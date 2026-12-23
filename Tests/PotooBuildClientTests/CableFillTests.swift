import BurrowCore
import Foundation
@testable import PotooBuildClient
import PotooInterface
import Synchronization
import Testing

@Suite(.timeLimit(.minutes(1)))
struct CableFillTests {
    enum Step: Equatable {
        case pause(hidden: Bool), resume, feed(String), waitsForQuiet
    }

    final class Steps: Sendable {
        private let stream: AsyncStream<Step>
        private let continuation: AsyncStream<Step>.Continuation

        init() { (stream, continuation) = AsyncStream.makeStream() }

        func add(_ step: Step) { continuation.yield(step) }

        func next(_ count: Int) async -> [Step] {
            var steps: [Step] = []
            var iterator = stream.makeAsyncIterator()
            while steps.count < count, let step = await iterator.next() { steps.append(step) }
            return steps
        }
    }

    final class RecordingFetch: FileFetch {
        let file = FileRef(of: Data(count: 1000))
        let progress = AsyncStream<FileProgress> { _ in }
        private let steps: Steps
        private let share: CableShare
        private let whileFeeding: @Sendable () async -> Void

        init(_ steps: Steps, _ share: CableShare, whileFeeding: @escaping @Sendable () async -> Void) {
            self.steps = steps
            self.share = share
            self.whileFeeding = whileFeeding
        }

        func pause() async {
            steps.add(.pause(hidden: share.cabled && !share.fromSources(share.latest)))
        }

        func resume() async { steps.add(.resume) }
        func cancel() async {}
        func allowRelay() async {}

        func feed(from location: FileLocation) async {
            steps.add(.feed(location.path))
            await whileFeeding()
        }
    }

    final class Quiet: Sendable {
        private let steps: Steps
        private let waiting = Mutex<AsyncStream<Void>.Continuation?>(nil)

        init(_ steps: Steps) { self.steps = steps }

        func wait() async {
            let (passes, pass) = AsyncStream.makeStream(of: Void.self)
            waiting.withLock { $0 = pass }
            steps.add(.waitsForQuiet)
            for await _ in passes {}
        }

        func passes() { waiting.withLock { $0 }?.finish() }
    }

    final class Cable: Sendable {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cable-\(UUID())")
        let changes: AsyncStream<Void>
        private let change: AsyncStream<Void>.Continuation

        init() throws {
            (changes, change) = AsyncStream.makeStream()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        func writes(_ size: Int) throws {
            try Data(count: size).write(to: CableFill.files(in: folder).part, options: .atomic)
            change.yield()
        }

        func finishes() throws {
            let files = CableFill.files(in: folder)
            try FileManager.default.moveItem(at: files.part, to: files.whole)
            change.yield()
        }
    }

    private let steps = Steps()
    private let share = CableShare(TransferProgress(downloaded: 300, toDownload: 1000, heldFromStart: 300))

    private func fill(from cable: Cable, quiet: Quiet, whileFeeding: @escaping @Sendable () async -> Void = {}, report: @escaping @Sendable (TransferProgress) -> Void = { _ in }) -> CableFill {
        CableFill(job: RecordingFetch(steps, share, whileFeeding: whileFeeding), files: CableFill.files(in: cable.folder), locations: (FileLocation(root: "t", path: CableWantList.partName), FileLocation(root: "t", path: CableWantList.wholeName)), quiet: { await quiet.wait() }, share: share, report: report)
    }

    @Test
    func theCableIsTheOnlySourceWhileItWritesAndItsBytesAreFedWhenItStops() async throws {
        let cable = try Cable()
        let quiet = Quiet(steps)
        let shown = Mutex<[TransferProgress]>([])
        let fill = fill(from: cable, quiet: quiet, report: { progress in shown.withLock { $0.append(progress) } })
        try cable.writes(600)
        async let running: Void = fill.run(cable.changes)
        #expect(await steps.next(2) == [.pause(hidden: true), .waitsForQuiet])
        try cable.writes(700)
        #expect(await steps.next(1) == [.waitsForQuiet])
        #expect(share.cabled)
        quiet.passes()
        #expect(await steps.next(2) == [.feed("cable.part"), .resume])
        #expect(!share.cabled)
        try cable.writes(800)
        #expect(await steps.next(2) == [.pause(hidden: true), .waitsForQuiet])
        try cable.finishes()
        await running
        #expect(await steps.next(2) == [.feed("cable"), .resume])
        #expect(!share.cabled)
        #expect(shown.withLock { $0.map(\.heldFromStart) } == [600, 700, 800])
        #expect(shown.withLock { $0.map(\.downloaded) } == [600, 700, 800])
    }

    @Test
    func aCablePluggedBackInWhileItsBytesAreFedLeavesTheFetchPaused() async throws {
        let cable = try Cable()
        let quiet = Quiet(steps)
        let fill = fill(from: cable, quiet: quiet, whileFeeding: {
            try? cable.writes(700)
            for _ in 0..<1000 { await Task.yield() }
        })
        try cable.writes(600)
        let running = Task { await fill.run(cable.changes) }
        defer { running.cancel() }
        #expect(await steps.next(2) == [.pause(hidden: true), .waitsForQuiet])
        quiet.passes()
        #expect(await steps.next(4) == [.feed("cable.part"), .resume, .pause(hidden: true), .waitsForQuiet])
        #expect(share.cabled)
    }
}
