import BurrowCore
import Foundation
@testable import PotooBuildClient
import PotooInterface
import Synchronization
import Testing

struct CableFillTests {
    final class RecordingFetch: FileFetch {
        let file = FileRef(of: Data(count: 1000))
        let progress = AsyncStream<FileProgress> { _ in }
        let calls = Mutex<[String]>([])
        let share: CableShare
        let hiddenAtPause = Mutex<[Bool]>([])
        init(_ share: CableShare) { self.share = share }
        func pause() async {
            let hidden = share.cabled && !share.fromSources(TransferProgress(downloaded: 300, toDownload: 1000))
            hiddenAtPause.withLock { $0.append(hidden) }
            calls.withLock { $0.append("pause") }
        }
        func resume() async { calls.withLock { $0.append("resume") } }
        func cancel() async {}
        func allowRelay() async {}
        func feed(from location: FileLocation) async { calls.withLock { $0.append("feed \(location.path)") } }
        var seen: [String] { calls.withLock { $0 } }
    }

    @Test
    func theCableIsTheOnlySourceWhileItWritesAndItsBytesAreFedWhenItStops() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cable-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let shown = Mutex<[TransferProgress]>([])
        let share = CableShare(TransferProgress(downloaded: 300, toDownload: 1000, heldFromStart: 300))
        let job = RecordingFetch(share)
        let files = CableFill.files(in: folder)
        let fill = CableFill(job: job, files: files, locations: (FileLocation(root: "t", path: CableWantList.partName), FileLocation(root: "t", path: CableWantList.wholeName)), quiet: .seconds(1), share: share) { progress in
            shown.withLock { $0.append(progress) }
        }
        let (changes, change) = AsyncStream.makeStream(of: Void.self)
        let running = Task { await fill.run(changes) }
        let part = folder.appending(path: CableWantList.partName)
        FileManager.default.createFile(atPath: part.path, contents: Data(count: 600))
        change.yield()
        try await until { shown.withLock { !$0.isEmpty } }
        #expect(job.seen.first == "pause")
        #expect(job.hiddenAtPause.withLock { $0 } == [true])
        #expect(shown.withLock { $0.first?.heldFromStart } == 600)
        #expect(shown.withLock { $0.first?.downloaded } == 600)
        try await until { job.seen == ["pause", "feed cable.part", "resume"] }
        #expect(!share.cabled)
        try Data(count: 800).write(to: part)
        change.yield()
        try await until { job.seen.count == 4 && job.seen.last == "pause" }
        try FileManager.default.moveItem(at: part, to: folder.appending(path: CableWantList.wholeName))
        change.yield()
        await running.value
        let seen = job.seen
        #expect(seen.prefix(4) == ["pause", "feed cable.part", "resume", "pause"])
        #expect(seen.filter { $0.hasPrefix("feed") }.last == "feed cable")
        #expect(seen.filter { $0 == "pause" }.count == seen.filter { $0 == "resume" }.count)
        #expect(!share.cabled)
    }

    private func until(_ condition: @Sendable () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(condition())
    }
}
