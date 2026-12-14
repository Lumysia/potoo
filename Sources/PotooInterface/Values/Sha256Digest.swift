import Crypto
import Foundation

extension Digest {
    /// The SHA-256 of the bytes, in the same form as file digests.
    public static func sha256(of data: Data) -> Digest {
        Digest("sha256:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }

    /// The SHA-256 of a file's bytes, read block by block, so a file of any size hashes in the
    /// memory of one block.
    public static func sha256(ofFile file: URL) throws(Reason) -> Digest {
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            throw Reason.notFound.with(["file": file.lastPathComponent])
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let block: Data?
            do {
                block = try handle.readBlock(upToCount: 8 << 20)
            } catch {
                throw Reason.unexpected.with(["operation": "read", "error": String(describing: error)])
            }
            guard let block, !block.isEmpty else { break }
            hasher.update(data: block)
        }
        return Digest("sha256:" + hasher.finalize().map { String(format: "%02x", $0) }.joined())
    }
}
