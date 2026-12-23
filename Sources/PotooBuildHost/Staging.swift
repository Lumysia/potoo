import Foundation
import PotooInterface

struct Staging {
    static let fixedDate = Date(timeIntervalSince1970: 946_684_800)

    let layout: HostLayout

    func packages(_ digests: [Digest], extensions: [Digest: String]) throws(Reason) -> URL {
        let sorted = Array(Set(digests)).sorted()
        let folder = layout.staged.appending(path: "packages").appending(path: try ContentStore.fileName(of: .sha256(of: Data(sorted.map(\.rawValue).joined(separator: "\n").utf8))))
        var names: [Digest: String] = [:]
        for digest in sorted {
            names[digest] = try ContentStore.fileName(of: digest) + (extensions[digest].map { ".\($0)" } ?? "")
        }
        try stage(sorted, into: folder, names: names)
        return folder
    }

    func codeMod(_ digest: Digest, name: String) throws(Reason) -> URL {
        let folder = layout.staged.appending(path: "code-mods").appending(path: try ContentStore.fileName(of: digest))
        try stage([digest], into: folder, names: [digest: name])
        return folder
    }

    private func stage(_ digests: [Digest], into folder: URL, names: [Digest: String]) throws(Reason) {
        guard !FileManager.default.fileExists(atPath: folder.path) else { return }
        let incoming = folder.deletingLastPathComponent().appending(path: ".incoming-\(UUID().uuidString)")
        do throws(Reason) {
            for digest in digests {
                guard let name = names[digest] else { throw Reason.notFound.with(["source": digest.rawValue]) }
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
