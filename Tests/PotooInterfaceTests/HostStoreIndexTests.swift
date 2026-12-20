import Foundation
import PotooInterface
import Testing

@Suite struct HostStoreIndexTests {
    @Test("only files that are there and as long as the chunk says are offered")
    func offersMatchingFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-index-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let whole = folder.appendingPathComponent("whole")
        let short = folder.appendingPathComponent("short")
        try Data(count: 10).write(to: whole)
        try Data(count: 4).write(to: short)
        let index = HostStoreIndex(files: ["a": whole.path, "b": short.path, "c": folder.appendingPathComponent("gone").path])

        let found = index.files(for: [
            Chunk(role: .code, digest: "a", size: 10),
            Chunk(role: .gameData, digest: "b", size: 10),
            Chunk(role: .dlc, digest: "c", size: 10),
            Chunk(role: .dlc, digest: "d", size: 10),
        ])
        #expect(found == ["a": whole])
    }

    @Test("the index survives a round trip")
    func roundTrip() throws {
        let index = HostStoreIndex(files: ["a": "/x/a", "b": "/x/b"])
        #expect(try JSONDecoder().decode(HostStoreIndex.self, from: JSONEncoder().encode(index)) == index)
    }
}
