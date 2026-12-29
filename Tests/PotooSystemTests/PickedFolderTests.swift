#if os(macOS)
import Foundation
import PotooInterface
import PotooTestSupport
import Synchronization
import Testing
@testable import PotooSystem

@Suite(.timeLimit(.minutes(1))) struct PickedFolderTests {
    private let disk = TemporaryFolder("picked")

    private func picked() throws -> (URL, PickedFolder) {
        let folder = disk.url.appendingPathComponent("Saves here", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (folder, PickedFolder(try PickedFolder.bookmark(of: folder)) { _ in })
    }

    @Test func aFolderIsFoundAgainAfterItMoved() async throws {
        let (folder, picked) = try picked(), moved = disk.url.appendingPathComponent("Elsewhere", isDirectory: true)
        #expect(try await picked.open().lastPathComponent == "Saves here")
        try FileManager.default.moveItem(at: folder, to: moved)
        #expect(try await picked.open().lastPathComponent == "Elsewhere")
    }

    @Test(arguments: [true, false]) func theFolderAtItsPathComesBeforeTheOneThatMoved(isOpen: Bool) async throws {
        let (folder, picked) = try picked(), moved = disk.url.appendingPathComponent("Elsewhere", isDirectory: true)
        if isOpen { _ = try await picked.open() }
        try FileManager.default.moveItem(at: folder, to: moved)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Potoo/Saves"), withIntermediateDirectories: true)
        #expect(try await picked.open().lastPathComponent == "Saves here")
    }

    @Test(arguments: [true, false]) func aDeletedFolderIsMissing(isInTrash: Bool) async throws {
        let (folder, picked) = try picked(), trash = disk.url.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        if isInTrash {
            try FileManager.default.moveItem(at: folder, to: trash.appendingPathComponent("Saves here"))
        } else {
            try FileManager.default.removeItem(at: folder)
        }
        await #expect(throws: Reason.saveFolderMissing) { try await picked.open() }
    }

    @Test func whatAnotherProgramWritesIsNoticed() async throws {
        let (folder, picked) = try picked(), told = Mutex(0)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("a/b"), withIntermediateDirectories: true)
        let signals = picked.signals()
        let counting = Task { for await _ in signals { told.withLock { $0 += 1 } } }
        defer { counting.cancel() }
        try await Task.sleep(for: .seconds(3))
        let before = told.withLock { $0 }
        let writing = Process()
        writing.executableURL = URL(fileURLWithPath: "/usr/bin/touch")
        writing.arguments = [folder.appendingPathComponent("a/b/c").path]
        try writing.run()
        writing.waitUntilExit()
        try await eventually { told.withLock { $0 } > before }
    }
}
#endif
