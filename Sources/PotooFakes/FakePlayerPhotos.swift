import Foundation
import PotooInterface
import PotooTestSupport

public struct FakePlayerPhotos: PlayerPhotos {
    private let temporary = TemporaryFolder("fake-photos")
    public var folder: URL { temporary.url }

    public init() {}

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
