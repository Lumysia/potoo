import Foundation

/// The chunk files of the build host this Mac runs, for a device that is this Mac: a chunk the
/// host already stores needs no transfer, the device's store links the host's file.
public protocol ThisMacChunks: Sendable {
    /// The host's stored file for each chunk it holds whole, by digest; empty unless `host` is
    /// the host this Mac runs. The file is the host's own: it is only read or linked, never
    /// written.
    func storedFiles(of chunks: [Chunk], from host: PersonRef) async -> [Digest: URL]
}
