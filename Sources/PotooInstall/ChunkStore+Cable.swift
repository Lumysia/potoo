import Foundation
import PotooInterface

extension ChunkStore {
    /// Rewrites the list of chunks a Mac on the cable may write, when the store was made to
    /// keep one: every chunk the running work still needs, in the order it fetches them, each
    /// with where the download already holds every byte from the start.
    func wantsChanged() {
        guard let announceCableWants else { return }
        var seen = Set<Digest>()
        let wants = reservations.sorted { $0.key < $1.key }.flatMap(\.value.chunks).compactMap { chunk -> CableWantList.Want? in
            guard seen.insert(chunk.digest).inserted, !folder.has(chunk.digest) else { return nil }
            return CableWantList.Want(digest: chunk.digest, size: chunk.size, folder: folder.downloadPath(chunk.digest), from: cableFrom[chunk.digest] ?? 0)
        }
        do throws(Reason) {
            try folder.writeCableWants(CableWantList(wants: wants))
            announceCableWants()
        } catch {
            log.problem("phase=cable-wants reason=\(error.logged)")
        }
    }

    /// Notes how far a download holds every byte from the start, and rewrites the list once that
    /// moved by a hundredth of the chunk, or fell because the transfer started over.
    func heldFromStart(_ digest: Digest, _ progress: TransferProgress) {
        guard announceCableWants != nil, transfers[digest] != nil else { return }
        let written = cableFrom[digest] ?? 0
        guard progress.heldFromStart < written || progress.heldFromStart - written >= max(progress.toDownload / 100, 1) else { return }
        cableFrom[digest] = progress.heldFromStart
        wantsChanged()
    }
}
