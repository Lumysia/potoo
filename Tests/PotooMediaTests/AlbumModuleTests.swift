import Foundation
import PotooInterface
import PotooMedia
import Testing

@Suite struct AlbumModuleTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-album-\(UUID().uuidString)", isDirectory: true)
    let lantern: TitleID = "0100000000010000"
    let harbour: TitleID = "0100000000020000"

    func write(_ name: String, into folder: URL, at time: TimeInterval) throws {
        let file = folder.appendingPathComponent(name)
        try Data([1]).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: time)], ofItemAtPath: file.path)
    }

    @Test func anAlbumIsItsFolderNewestFirstAndOnlyPicturesAndVideosCount() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let albums = AlbumModule(root: root)
        let folder = try await albums.folder(of: lantern)
        #expect(folder.path.hasSuffix("/0100000000010000"))
        try write("first.png", into: folder, at: 100)
        try write("second.PNG", into: folder, at: 300)
        try write("clip.mp4", into: folder, at: 200)
        try write(".dm-shot-1.tmp.png", into: folder, at: 400)
        try write("notes.txt", into: folder, at: 500)
        try write("pier.jpg", into: try await albums.folder(of: harbour), at: 250)

        let items = await albums.items(of: lantern)
        #expect(items.map(\.location.lastPathComponent) == ["second.PNG", "clip.mp4", "first.png"])
        #expect(items.map(\.kind) == [.screenshot, .recording, .screenshot])
        #expect(items.first?.id == "0100000000010000/second.PNG")
        #expect(await albums.items(of: nil).map(\.location.lastPathComponent) == ["second.PNG", "pier.jpg", "clip.mp4", "first.png"])
    }

    @Test func removingAnItemDeletesItsFileAndSaysWhichAlbumChanged() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let albums = AlbumModule(root: root)
        let folder = try await albums.folder(of: lantern)
        try write("first.png", into: folder, at: 100)
        var changes = albums.changes().makeAsyncIterator()
        let item = try #require(await albums.items(of: lantern).first)
        try await albums.remove(item.id)
        #expect(await changes.next() == lantern)
        #expect(!FileManager.default.fileExists(atPath: item.location.path))
        #expect(await albums.items(of: lantern).isEmpty)
        await #expect(throws: Reason.notFound) { try await albums.remove(item.id) }
    }
}
