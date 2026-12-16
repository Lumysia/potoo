#if canImport(Darwin)
import Foundation
import Testing
@testable import PotooICloud

@Suite struct SharedFilesTests {
    @Test func whatOnlyThisDeviceHadMovesInAndTheSharedCopyWins() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-shared-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let local = root.appendingPathComponent("local/Cheats", isDirectory: true), shared = root.appendingPathComponent("cloud/Cheats", isDirectory: true)
        try FileManager.default.createDirectory(at: local.appendingPathComponent("0100000000001234"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: shared.appendingPathComponent("0100000000001234"), withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: local.appendingPathComponent("0100000000001234/A.enabled"))
        try Data("only here".utf8).write(to: local.appendingPathComponent("0100000000001234/B.txt"))
        try Data("theirs".utf8).write(to: shared.appendingPathComponent("0100000000001234/A.enabled"))

        ICloudSharedFiles.moveIn(local, to: shared) { try FileManager.default.moveItem(at: $0, to: $1) }

        #expect(try String(contentsOf: shared.appendingPathComponent("0100000000001234/A.enabled"), encoding: .utf8) == "theirs")
        #expect(try String(contentsOf: shared.appendingPathComponent("0100000000001234/B.txt"), encoding: .utf8) == "only here")
        #expect(!FileManager.default.fileExists(atPath: local.path))
        ICloudSharedFiles.moveIn(local, to: shared) { try FileManager.default.moveItem(at: $0, to: $1) }
    }
}
#endif
