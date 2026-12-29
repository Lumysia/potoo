import Foundation
import PotooInterface
import Testing
@testable import PotooICloud

@Suite struct FolderListingTests {
    private struct Place {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("listing-\(UUID().uuidString)", isDirectory: true)
        var folder: URL { root.appendingPathComponent("a/lineage", isDirectory: true) }
        var gone: URL { root.appendingPathComponent("gone", isDirectory: true) }

        init() throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appendingPathComponent("phone.lineage"))
        }

        func remove() {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: root)
        }
    }

    @Test func aFolderIsListedAndOneThatIsNotThereIsEmpty() throws {
        let place = try Place()
        defer { place.remove() }
        #expect(try FolderListing.files(under: place.root).map(\.lastPathComponent) == ["phone.lineage"])
        #expect(try FolderListing.files(in: place.folder).map(\.lastPathComponent) == ["phone.lineage"])
        #expect(try FolderListing.files(in: place.root).isEmpty)
        #expect(try FolderListing.files(under: place.gone).isEmpty)
        #expect(try FolderListing.files(in: place.gone).isEmpty)
    }

    @Test func aFileInPlaceOfAFolderIsNotAnEmptyFolder() throws {
        let place = try Place(), file = place.folder.appendingPathComponent("phone.lineage")
        defer { place.remove() }
        #expect(throws: Reason.self) { try FolderListing.files(in: file) }
        #expect(throws: Reason.self) { try FolderListing.files(under: file) }
    }

    @Test(.disabled(if: geteuid() == 0, "root reads every folder")) func aFolderThatCannotBeReadIsNotTakenForEmpty() throws {
        let place = try Place()
        defer { place.remove() }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: place.folder.path)
        #expect(throws: Reason.self) { try FolderListing.files(in: place.folder) }
        #expect(throws: Reason.self) { try FolderListing.files(under: place.folder) }
        #expect(throws: Reason.self) { try FolderListing.files(under: place.root) }
    }
}
