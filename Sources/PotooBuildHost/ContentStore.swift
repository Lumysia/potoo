import struct Crypto.SHA256
import Foundation
import PotooInterface

/// A folder of immutable files named by the SHA-256 of their bytes. A file enters by being
/// cloned in and hashed there, so the digest always describes the stored copy, whatever happens
/// to the original afterwards.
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

    /// Clones `file` in, hashes the clone and keeps it under its digest; an equal file already
    /// stored is kept and the new clone dropped. A file that is still an unwritten clone of a
    /// stored one is that file, so it is not read again.
    public func add(_ file: URL) throws(Reason) -> Digest {
        if let known = storedClone(of: file) { return known }
        let incoming = folder.appending(path: ".incoming-\(UUID().uuidString)")
        try FileCloner.clone(file, to: incoming)
        do {
            let digest = try Self.sha256(of: incoming)
            let stored = try url(of: digest)
            if FileManager.default.fileExists(atPath: stored.path) {
                try FileCloner.remove(incoming)
            } else {
                try FileCloner.makeReadOnly(incoming)
                try FileCloner.move(incoming, to: stored)
            }
            remember(stored, as: digest)
            return digest
        } catch {
            try? FileCloner.remove(incoming)
            throw error
        }
    }

    public func remove(_ digest: Digest) throws(Reason) {
        let stored = try url(of: digest)
        if let identity = CloneIdentity.of(stored) { try FileCloner.remove(clones.appending(path: identity.key)) }
        try FileCloner.remove(stored)
    }

    private var clones: URL { folder.appending(path: ".clones") }

    private func storedClone(of file: URL) -> Digest? {
        guard let identity = CloneIdentity.of(file), let name = try? String(contentsOf: clones.appending(path: identity.key), encoding: .utf8) else { return nil }
        let digest = Digest("sha256:" + name)
        guard let stored = try? url(of: digest), CloneIdentity.of(stored) == identity else { return nil }
        return digest
    }

    private func remember(_ stored: URL, as digest: Digest) {
        guard let identity = CloneIdentity.of(stored), let name = try? Self.fileName(of: digest) else { return }
        try? FileManager.default.createDirectory(at: clones, withIntermediateDirectories: true)
        try? Data(name.utf8).write(to: clones.appending(path: identity.key))
    }

    public static func sha256(of file: URL) throws(Reason) -> Digest {
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            throw Reason.notFound.with(["file": file.lastPathComponent])
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let block: Data?
            do {
                block = try handle.read(upToCount: 8 << 20)
            } catch {
                throw Reason.unexpected.with(["operation": "read", "error": String(describing: error)])
            }
            guard let block, !block.isEmpty else { break }
            hasher.update(data: block)
        }
        return Digest("sha256:" + hasher.finalize().map { String(format: "%02x", $0) }.joined())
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
