import Foundation
import PotooInterface

public actor FakeThisMacChunks: ThisMacChunks {
    public let host: PersonRef
    public private(set) var asked: [Digest] = []
    private var held: [Digest: URL] = [:]

    public init(host: PersonRef) {
        self.host = host
    }

    public func hold(_ digest: Digest, at file: URL) {
        held[digest] = file
    }

    public func drop(_ digest: Digest) {
        held[digest] = nil
    }

    public func storedFiles(of chunks: [Chunk], from host: PersonRef) async -> [Digest: URL] {
        asked.append(contentsOf: chunks.map(\.digest))
        guard host == self.host else { return [:] }
        return Dictionary(chunks.compactMap { chunk in held[chunk.digest].map { (chunk.digest, $0) } }, uniquingKeysWith: { first, _ in first })
    }
}
