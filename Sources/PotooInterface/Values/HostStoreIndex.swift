import Foundation

/// Where a build host keeps the files behind the chunks it offers, written for the app beside it
/// into the `activity` folder of its home whenever its stored builds change: each chunk id the
/// host answers to with the path of the stored file.
public struct HostStoreIndex: Codable, Hashable, Sendable {
    public static let fileName = "host-store.json"

    public var files: [String: String]

    public init(files: [String: String] = [:]) {
        self.files = files
    }

    /// The stored files that are there now and as long as the chunks say, by digest.
    public func files(for chunks: [Chunk]) -> [Digest: URL] {
        var found: [Digest: URL] = [:]
        for chunk in chunks {
            guard let path = files[chunk.digest.rawValue],
                  let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? NSNumber,
                  size.int64Value == chunk.size else { continue }
            found[chunk.digest] = URL(fileURLWithPath: path)
        }
        return found
    }
}
