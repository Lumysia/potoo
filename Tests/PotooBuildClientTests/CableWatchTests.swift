import Foundation
import PotooBuildClient
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct CableWatchTests {
    @Test func theCableFileIsFollowedFromTheMomentItComes() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cable-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var changes = CableWatch.changes(in: folder).makeAsyncIterator()
        let part = folder.appending(path: CableWantList.partName)
        try Data("one".utf8).write(to: part)
        #expect(await changes.next() != nil)
        let handle = try FileHandle(forWritingTo: part)
        try handle.seekToEnd()
        for _ in 0..<3 {
            try handle.write(contentsOf: Data("more".utf8))
            #expect(await changes.next() != nil)
        }
        try handle.close()
    }
}
