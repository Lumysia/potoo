import Foundation
import PotooInterface

public struct Download: Codable, Hashable, Sendable {
    public var url: String
    public var sha256: Digest

    public init(url: String, sha256: Digest) {
        self.url = url
        self.sha256 = sha256
    }
}
