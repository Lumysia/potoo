import BurrowCore
import Foundation
import PotooInterface

extension PlayerPhoto {
    /// The photo `jpeg` makes: the digest Burrow gives the same bytes as a file.
    public init(of jpeg: Data) {
        self.init(FileRef(of: jpeg))
    }

    public init(_ file: FileRef) {
        self.init(digest: Digest(file.id.description), size: Int(file.size))
    }

    /// The Burrow file this photo is, nil when its digest isn't one.
    public var file: FileRef? {
        FileID(digest.rawValue).map { FileRef(id: $0, size: UInt64(size)) }
    }
}
