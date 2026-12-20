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

    private func identity(_ url: URL) -> [UInt64]? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let file = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
              let volume = (attributes[.systemNumber] as? NSNumber)?.uint64Value else { return nil }
        return [volume, file]
    }

    private func attribute(_ key: FileAttributeKey, of url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[key]) as? NSNumber)?.intValue ?? -1
    }

    @Test func aFileAddedIsCopiedAndTheOriginalStaysItsOwn() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ContentStore(folder: root.appending(path: "chunks"))
        let part = try write("first", to: "part.bin")
        let digest = try store.add(part)
        let stored = try store.url(of: digest)
        #expect(identity(stored) != identity(part))
        #expect(attribute(.referenceCount, of: part) == 1)
        #expect(attribute(.posixPermissions, of: part) != 0o444)
        #expect(attribute(.posixPermissions, of: stored) == 0o444)
        #expect(try store.add(part) == digest)
    }

    @Test func aFileAdoptedBecomesASecondNameOfTheStoredFile() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ContentStore(folder: root.appending(path: "chunks"))
        let part = try write("first", to: "out/part.bin")
        let digest = try store.adopt(part)
        let stored = try store.url(of: digest)
        #expect(digest == (try Digest.sha256(ofFile: part)))
        #expect(identity(stored) == identity(part))
        #expect(attribute(.referenceCount, of: stored) == 2)
        #expect(attribute(.posixPermissions, of: stored) == 0o444)
        try FileManager.default.removeItem(at: root.appending(path: "work/out"))
        #expect(try Digest.sha256(ofFile: stored) == digest)
        #expect(try store.add(stored) == digest)
    }

    @Test func anAdoptedFileEqualToAStoredOneLeavesTheStoredOneAndTheNewFileAlone() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ContentStore(folder: root.appending(path: "chunks"))
        let first = try write("same", to: "first.bin")
        let second = try write("same", to: "second.bin")
        let digest = try store.adopt(first)
        #expect(try store.adopt(second) == digest)
        #expect(identity(try store.url(of: digest)) == identity(first))
        #expect(attribute(.referenceCount, of: second) == 1)
        #expect(attribute(.posixPermissions, of: second) != 0o444)
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.folder.path) == [try ContentStore.fileName(of: digest)])
    }

    @Test(.enabled(if: otherVolume != nil)) func aFileOnAnotherVolumeIsAdoptedByCopy() throws {
        let elsewhere = try #require(Self.otherVolume).appending(path: "content-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: elsewhere) }
        let store = ContentStore(folder: root.appending(path: "chunks"))
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let part = elsewhere.appending(path: "part.bin")
        try Data("first".utf8).write(to: part)
        let digest = try store.adopt(part)
        let stored = try store.url(of: digest)
        #expect(identity(stored) != identity(part))
        #expect(try Digest.sha256(ofFile: stored) == digest)
        #expect(attribute(.posixPermissions, of: stored) == 0o444)
    }

    static let otherVolume: URL? = {
        let candidate = URL(fileURLWithPath: "/dev/shm")
        func volume(_ url: URL) -> UInt64? { (try? FileManager.default.attributesOfItem(atPath: url.path)[.systemNumber] as? NSNumber)?.uint64Value }
        guard FileManager.default.fileExists(atPath: candidate.path), volume(candidate) != volume(FileManager.default.temporaryDirectory) else { return nil }
        return candidate
    }()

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
        #expect(after == (try Digest.sha256(ofFile: part)))
        #expect(try Digest.sha256(ofFile: try store.url(of: before)) == before)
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
