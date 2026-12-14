import Foundation
import PotooInterface

/// Photos in a folder of their own, the way the pictures folder holds them, so a fake Burrow
/// can be given the same folder as its file root. An image is already as small as a photo gets.
public struct FakePlayerPhotos: PlayerPhotos {
    public let folder: URL

    public init(folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("fake-photos-\(UUID().uuidString)", isDirectory: true)) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    public func prepare(_ image: Data) async -> Data? {
        image.isEmpty ? nil : image
    }

    public func keep(_ jpeg: Data, as photo: PlayerPhoto) throws(Reason) {
        do {
            try jpeg.write(to: folder.appendingPathComponent(photo.fileName))
        } catch {
            throw Reason(error)
        }
    }

    public func jpeg(of photo: PlayerPhoto) -> Data? {
        try? Data(contentsOf: folder.appendingPathComponent(photo.fileName))
    }

    public func remove(_ photo: PlayerPhoto) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(photo.fileName))
    }
}
