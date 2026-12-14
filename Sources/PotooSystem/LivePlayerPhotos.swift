import Foundation
import PotooInterface

/// The photos as files in the pictures folder, which Burrow also fetches friends' photos into.
public struct LivePlayerPhotos: PlayerPhotos {
    private let storage: any AppStorage

    public init(storage: any AppStorage) {
        self.storage = storage
    }

    public func prepare(_ image: Data) async -> Data? {
        #if canImport(ImageIO)
        await Task.detached { SquarePhoto.jpeg(from: image) }.value
        #else
        nil
        #endif
    }

    public func keep(_ jpeg: Data, as photo: PlayerPhoto) throws(Reason) {
        guard jpeg.count == photo.size else { throw Reason.malformed.with(["photo": photo.digest.rawValue]) }
        do {
            try jpeg.write(to: url(of: photo), options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    public func jpeg(of photo: PlayerPhoto) -> Data? {
        guard let data = try? Data(contentsOf: url(of: photo)), data.count == photo.size else { return nil }
        return data
    }

    public func remove(_ photo: PlayerPhoto) {
        try? FileManager.default.removeItem(at: url(of: photo))
    }

    private func url(of photo: PlayerPhoto) -> URL {
        storage.folder(.pictures).appendingPathComponent(photo.fileName)
    }
}
