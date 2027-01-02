import Foundation
import PotooInterface

public struct Download: Codable, Hashable, Sendable {
    public var url: String
    public var sha256: Digest
    /// How large the file is, where its release says so.
    public var bytes: Int64?

    public init(url: String, sha256: Digest, bytes: Int64? = nil) {
        self.url = url
        self.sha256 = sha256
        self.bytes = bytes
    }

    /// The size only describes the file, so a release that began to say it still names the same one.
    public static func == (one: Download, other: Download) -> Bool { one.url == other.url && one.sha256 == other.sha256 }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(url)
        hasher.combine(sha256)
    }
}
