import Foundation
import PotooInterface
import Testing

struct FolderSwapTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString)", isDirectory: true)

    private func folder(_ name: String, holding text: String) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appendingPathComponent("file"))
        return folder
    }

    @Test func theNewFolderTakesThePlaceAndNothingElseStays() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let place = root.appendingPathComponent("place", isDirectory: true)
        for text in ["first", "second"] {
            try FolderSwap.put(folder("new", holding: text), at: place)
            #expect(try String(contentsOf: place.appendingPathComponent("file"), encoding: .utf8) == text)
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["place"])
        }
    }

    #if os(Linux)
    @Test func thePlaceIsNeverEmptyWhileFoldersAreSwapped() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let place = try folder("place", holding: "first")
        let watching = Task.detached {
            var gone = 0
            while !Task.isCancelled {
                if !FileManager.default.fileExists(atPath: place.path) { gone += 1 }
            }
            return gone
        }
        defer { watching.cancel() }
        try await Task.detached {
            for round in 0..<500 {
                try FolderSwap.put(folder("new", holding: "\(round)"), at: place)
            }
        }.value
        watching.cancel()
        #expect(await watching.value == 0)
    }
    #endif

    @Test func aNewFolderThatIsntThereLeavesTheOldOne() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let place = try folder("place", holding: "first")
        #expect(throws: Reason.self) { try FolderSwap.put(root.appendingPathComponent("gone"), at: place) }
        #expect(try String(contentsOf: place.appendingPathComponent("file"), encoding: .utf8) == "first")
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["place"])
    }
}
