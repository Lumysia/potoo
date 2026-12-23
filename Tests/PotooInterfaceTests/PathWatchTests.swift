import Dispatch
import Foundation
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct PathWatchTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "path-watch-\(UUID().uuidString)")
    let queue = DispatchQueue(label: "path-watch-tests")

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func watch(_ url: URL) throws -> (watch: PathWatch, changes: AsyncStream<PathWatch.Change>) {
        let (changes, continuation) = AsyncStream.makeStream(of: PathWatch.Change.self)
        return (try #require(PathWatch(url, on: queue) { continuation.yield($0) }), changes)
    }

    @Test func aFileThatGrowsAndThenLeaves() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "lines")
        try Data("one".utf8).write(to: file)
        let (watch, changes) = try watch(file)
        var iterator = changes.makeAsyncIterator()
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("two".utf8))
        try handle.close()
        #expect(await iterator.next() == .contents)
        try FileManager.default.moveItem(at: file, to: folder.appending(path: "elsewhere"))
        while let change = await iterator.next(), change != .gone {}
        withExtendedLifetime(watch) {}
    }

    @Test func aFolderTellsOfNewEntries() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let (watch, changes) = try watch(folder)
        try Data().write(to: folder.appending(path: "new"))
        var iterator = changes.makeAsyncIterator()
        #expect(await iterator.next() == .contents)
        withExtendedLifetime(watch) {}
    }

    @Test func nothingIsWatchedWhereNothingIs() {
        #expect(PathWatch(folder.appending(path: "absent"), on: queue) { _ in } == nil)
        try? FileManager.default.removeItem(at: folder)
    }
}
