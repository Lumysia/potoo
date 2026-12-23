import BurrowCore
import Foundation
import PotooInterface

extension PlayerPhoto {
    public init(of jpeg: Data) {
        self.init(FileRef(of: jpeg))
    }

    public init(_ file: FileRef) {
        self.init(digest: Digest(file.id.description), size: Int(file.size))
    }

    public var file: FileRef? {
        FileID(digest.rawValue).map { FileRef(id: $0, size: UInt64(size)) }
    }
}
