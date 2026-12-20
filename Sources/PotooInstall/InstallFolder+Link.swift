import Foundation
import PotooInterface

extension InstallFolder {
    /// Whether `file` is on the store's volume, so the store can hold a link to it.
    func canLink(_ file: URL) -> Bool {
        guard let volume = Self.volume(of: file), volume == Self.volume(of: chunks) else { return false }
        return true
    }

    /// Fills the download of a chunk with a hard link to `file`, dropping what was downloaded
    /// before. The file stays another folder's too: it is only linked, never written.
    func fillDownload(of digest: Digest, withLinkTo file: URL) throws(Reason) {
        removeDownload(digest)
        let destination = try startDownload(digest)
        guard Self.makeLink(file, destination) else {
            let failure = errno
            removeDownload(digest)
            throw Reason(NSError(domain: NSPOSIXErrorDomain, code: Int(failure)))
        }
    }

    /// Makes the stored chunk a link to `file`, replacing the file the store held, without a
    /// moment in which the chunk is missing.
    func replace(_ digest: Digest, withLinkTo file: URL) throws(Reason) {
        try fillDownload(of: digest, withLinkTo: file)
        guard rename(download(digest).path, chunk(digest).path) == 0 else {
            let failure = errno
            removeDownload(digest)
            throw Reason(NSError(domain: NSPOSIXErrorDomain, code: Int(failure)))
        }
        removeDownload(digest)
    }

    /// Whether the stored chunk and `file` are one file under two names.
    func isShared(_ digest: Digest, with file: URL) -> Bool {
        guard let stored = Self.identity(of: chunk(digest)) else { return false }
        return stored == Self.identity(of: file)
    }

    private static func makeLink(_ source: URL, _ destination: URL) -> Bool {
        link(source.path, destination.path) == 0
    }

    private static func volume(of url: URL) -> UInt64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.systemNumber] as? NSNumber)?.uint64Value
    }

    private static func identity(of url: URL) -> [UInt64]? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let number = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
              let system = (attributes[.systemNumber] as? NSNumber)?.uint64Value else { return nil }
        return [system, number]
    }
}
