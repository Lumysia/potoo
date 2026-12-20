import Foundation
import PotooInterface

/// The chunk files of a build host this Mac runs, kept in a table the test fills: `hold` plays
/// the host storing a file, `drop` the host cleaning it up.
public actor FakeThisMacChunks: ThisMacChunks {
    public let host: PersonID
    public private(set) var asked: [Digest] = []
    private var held: [Digest: URL] = [:]

    public init(host: PersonID) {
        self.host = host
    }

    public func hold(_ digest: Digest, at file: URL) {
        held[digest] = file
    }

    public func drop(_ digest: Digest) {
        held[digest] = nil
    }

    public func storedFiles(of chunks: [Chunk], from host: PersonID) async -> [Digest: URL] {
        asked.append(contentsOf: chunks.map(\.digest))
        guard host == self.host else { return [:] }
        return Dictionary(chunks.compactMap { chunk in held[chunk.digest].map { (chunk.digest, $0) } }, uniquingKeysWith: { first, _ in first })
    }
}
