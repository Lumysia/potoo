import Foundation
import PotooInterface

/// A folder of immutable files named by the SHA-256 of their bytes. A file enters under a name
/// of its own and is hashed there, so the digest always describes the stored file, and it is
/// read-only from then on. A file somebody else owns is copied in (cloned where the volume can,
/// which only saves space); a file the host made and deletes afterwards is linked in, as a second
/// name of the same file, so nothing is written twice.
public struct ContentStore: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    public func url(of digest: Digest) throws(Reason) -> URL {
        folder.appending(path: try Self.fileName(of: digest))
    }

    public func contains(_ digest: Digest) -> Bool {
        guard let url = try? url(of: digest) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    public func size(of digest: Digest) throws(Reason) -> Int64 {
        try Self.size(of: try url(of: digest))
    }

    /// Copies `file` in and keeps the copy under its digest; an equal file already stored is kept
    /// and the new copy dropped. The original is left as it is and may change afterwards.
    public func add(_ file: URL) throws(Reason) -> Digest {
        let incoming = incomingName()
        try FileCloner.clone(file, to: incoming)
        return try keep(incoming)
    }

    /// Links `file` in, a file the host made that nothing writes again, and keeps it under its
    /// digest, read-only for both names; where a link can't be made (another volume) it is copied.
    /// An equal file already stored is kept and `file` is left as it is.
    public func adopt(_ file: URL) throws(Reason) -> Digest {
        let incoming = incomingName()
        do throws(Reason) {
            try FileCloner.hardLink(file.resolvingSymlinksInPath(), to: incoming)
        } catch {
            try FileCloner.clone(file, to: incoming)
        }
        return try keep(incoming)
    }

    public func remove(_ digest: Digest) throws(Reason) {
        try FileCloner.remove(try url(of: digest))
    }

    private func incomingName() -> URL {
        folder.appending(path: ".incoming-\(UUID().uuidString)")
    }

    private func keep(_ incoming: URL) throws(Reason) -> Digest {
        do {
            let digest = try Digest.sha256(ofFile: incoming)
            let stored = try url(of: digest)
            if FileManager.default.fileExists(atPath: stored.path) {
                try FileCloner.remove(incoming)
            } else {
                try FileCloner.makeReadOnly(incoming)
                try FileCloner.move(incoming, to: stored)
            }
            return digest
        } catch {
            try? FileCloner.remove(incoming)
            throw error
        }
    }

    public static func size(of file: URL) throws(Reason) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path), let size = attributes[.size] as? NSNumber else {
            throw Reason.notFound.with(["file": file.lastPathComponent])
        }
        return size.int64Value
    }

    /// The hex part of a SHA-256 digest, the only kind this store holds.
    public static func fileName(of digest: Digest) throws(Reason) -> String {
        let prefix = "sha256:"
        let raw = digest.rawValue
        guard raw.hasPrefix(prefix) else { throw Reason.malformed.with(["digest": raw]) }
        let hex = raw.dropFirst(prefix.count)
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else {
            throw Reason.malformed.with(["digest": raw])
        }
        return String(hex)
    }
}
