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
        func pause() async { calls.withLock { $0.append("pause") } }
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
        let job = RecordingFetch()
        let shown = Mutex<[TransferProgress]>([])
        let share = CableShare(TransferProgress(downloaded: 300, toDownload: 1000, heldFromStart: 300))
        let files = CableFill.files(in: folder)
        let fill = CableFill(job: job, files: files, locations: (FileLocation(root: "t", path: CableWantList.partName), FileLocation(root: "t", path: CableWantList.wholeName)), quiet: .milliseconds(300), share: share) { progress in
            shown.withLock { $0.append(progress) }
        }
        let (changes, change) = AsyncStream.makeStream(of: Void.self)
        let running = Task { await fill.run(changes) }
        let part = folder.appending(path: CableWantList.partName)
        FileManager.default.createFile(atPath: part.path, contents: Data(count: 600))
        change.yield()
        try await until { job.seen == ["pause"] }
        #expect(share.cabled)
        #expect(!share.fromSources(TransferProgress(downloaded: 300, toDownload: 1000)))
        #expect(shown.withLock { $0.last?.heldFromStart } == 600)
        #expect(shown.withLock { $0.last?.downloaded } == 600)
        try await until { job.seen == ["pause", "feed cable.part", "resume"] }
        #expect(!share.cabled)
        try Data(count: 800).write(to: part)
        change.yield()
        try await until { job.seen.count == 4 && job.seen.last == "pause" }
        try FileManager.default.moveItem(at: part, to: folder.appending(path: CableWantList.wholeName))
        change.yield()
        await running.value
        #expect(job.seen == ["pause", "feed cable.part", "resume", "pause", "feed cable", "resume"])
    }

    private func until(_ condition: @Sendable () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(condition())
    }
}
