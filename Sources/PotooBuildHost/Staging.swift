import Foundation
import PotooInterface

/// Puts stored sources where an engine reads them, at paths and with dates that depend on their
/// content alone: engines that key steps by file name, size and date then reuse a step exactly
/// when its inputs are the same bytes, wherever the originals came from.
struct Staging {
    static let fixedDate = Date(timeIntervalSince1970: 946_684_800)

    let layout: HostLayout

    func packages(_ digests: [Digest], extensions: [Digest: String]) throws(Reason) -> URL {
        let sorted = Array(Set(digests)).sorted()
        let folder = layout.staged.appending(path: "packages").appending(path: try ContentStore.fileName(of: .sha256(of: Data(sorted.map(\.rawValue).joined(separator: "\n").utf8))))
        try stage(sorted, into: folder, extensions: extensions)
        return folder
    }

    func codeMod(_ digest: Digest, extension ext: String) throws(Reason) -> URL {
        let folder = layout.staged.appending(path: "code-mods").appending(path: try ContentStore.fileName(of: digest))
        try stage([digest], into: folder, extensions: [digest: ext])
        return folder
    }

    private func stage(_ digests: [Digest], into folder: URL, extensions: [Digest: String]) throws(Reason) {
        guard !FileManager.default.fileExists(atPath: folder.path) else { return }
        let incoming = folder.deletingLastPathComponent().appending(path: ".incoming-\(UUID().uuidString)")
        do {
            for digest in digests {
                let name = try ContentStore.fileName(of: digest) + (extensions[digest].map { ".\($0)" } ?? "")
                let file = incoming.appending(path: name)
                try FileCloner.clone(try layout.sources.url(of: digest), to: file)
                try FileCloner.setModificationDate(Self.fixedDate, of: file)
            }
            try FileCloner.move(incoming, to: folder)
        } catch {
            try? FileCloner.remove(incoming)
            throw error
        }
    }
}
