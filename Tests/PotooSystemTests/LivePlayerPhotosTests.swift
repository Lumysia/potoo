import Foundation
import PotooInterface
@testable import PotooSystem
import Testing

struct LivePlayerPhotosTests {
    private struct Storage: AppStorage {
        let root: URL
        func folder(_ folder: AppFolder) -> URL { root.appendingPathComponent(folder.rawValue, isDirectory: true) }
        func availableBytes(in folder: AppFolder) async throws(Reason) -> Int64 { 0 }
    }

    private func photos() throws -> (LivePlayerPhotos, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("photos-\(UUID().uuidString)", isDirectory: true)
        let storage = Storage(root: root)
        try FileManager.default.createDirectory(at: storage.folder(.pictures), withIntermediateDirectories: true)
        return (LivePlayerPhotos(storage: storage), root)
    }

    @Test func aKeptPhotoReadsBackUntilItIsRemoved() throws {
        let (photos, root) = try photos()
        defer { try? FileManager.default.removeItem(at: root) }
        let jpeg = Data("jpeg".utf8)
        let photo = PlayerPhoto(digest: "abc", size: jpeg.count)
        #expect(photos.jpeg(of: photo) == nil)
        try photos.keep(jpeg, as: photo)
        #expect(photos.jpeg(of: photo) == jpeg)
        photos.remove(photo)
        #expect(photos.jpeg(of: photo) == nil)
    }

    @Test func aFileOfAnotherSizeIsNotThePhoto() throws {
        let (photos, root) = try photos()
        defer { try? FileManager.default.removeItem(at: root) }
        let photo = PlayerPhoto(digest: "abc", size: 10)
        #expect(throws: Reason.self) { try photos.keep(Data("short".utf8), as: photo) }
        try Data("short".utf8).write(to: root.appendingPathComponent("pictures/\(photo.fileName)"))
        #expect(photos.jpeg(of: photo) == nil)
    }
}
