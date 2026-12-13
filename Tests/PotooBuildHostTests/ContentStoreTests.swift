import Foundation
import PotooBuildHost
import PotooInterface
import Testing

struct ContentStoreTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "content-store-\(UUID().uuidString)")

    private func write(_ text: String, to name: String) throws -> URL {
        let url = root.appending(path: "work").appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test func aCloneOfAStoredFileIsTheStoredFile() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ContentStore(folder: root.appending(path: "chunks"))
        let part = try write("first", to: "part.bin")
        let digest = try store.add(part)
        let copy = root.appending(path: "work/copy.bin")
        try FileCloner.clone(part, to: copy)
        #expect(try store.add(copy) == digest)
        #expect(try store.add(part) == digest)
    }

    @Test func aFileWrittenAfterItWasStoredIsHashedAgain() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ContentStore(folder: root.appending(path: "chunks"))
        let part = try write("first", to: "part.bin")
        let before = try store.add(part)
        let handle = try FileHandle(forWritingTo: part)
        try handle.write(contentsOf: Data("other".utf8))
        try handle.close()
        let after = try store.add(part)
        #expect(after != before)
        #expect(after == (try ContentStore.sha256(of: part)))
        #expect(try ContentStore.sha256(of: try store.url(of: before)) == before)
    }

    @Test func aRemovedChunkIsHashedAgain() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ContentStore(folder: root.appending(path: "chunks"))
        let part = try write("first", to: "part.bin")
        let digest = try store.add(part)
        try store.remove(digest)
        #expect(try store.add(part) == digest)
        #expect(store.contains(digest))
    }
}
