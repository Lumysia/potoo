import Foundation
import PotooInterface
import PotooSystem
import PotooTestSupport
import Synchronization
import Testing

@Suite("Changes in a folder", .timeLimit(.minutes(1)))
struct FolderChangesTests {
    private static let app: @Sendable (URL) -> AsyncStream<Void> = { FolderChanges.stream(in: $0) }
    private static let watches: @Sendable (URL) -> AsyncStream<Void> = { PathWatch.changes(in: $0, depth: 3) }

    @Test("a file rewritten where it lies is told, through what this system's app uses and through watches", arguments: [true, false])
    func rewrittenInPlace(asTheAppDoes: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("folder-changes-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("game/mod/files/a.bin")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("1".utf8).write(to: file)

        let told = Mutex(0)
        let stream = (asTheAppDoes ? Self.app : Self.watches)(root)
        let counting = Task { for await _ in stream { told.withLock { $0 += 1 } } }
        defer { counting.cancel() }
        try await Task.sleep(for: .seconds(3))
        let before = told.withLock { $0 }
        try Data("a longer one".utf8).write(to: file)
        try await eventually { told.withLock { $0 } > before }
    }
}
