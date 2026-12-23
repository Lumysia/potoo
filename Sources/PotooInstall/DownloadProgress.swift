import Foundation
import PotooInterface

/// A download's progress: bytes already on the device, and each missing chunk's transfer, which
/// itself may reuse pieces found locally.
struct DownloadProgress: Sendable {
    var reusedLocally: Int64
    var chunks: [Digest: TransferProgress]
    private var reported: Set<Digest> = []
    private var rate = TransferRate()

    init(reusedLocally: Int64, chunks: [Digest: TransferProgress], startedAt now: Date) {
        self.reusedLocally = reusedLocally
        self.chunks = chunks
        rate.moved(0, at: now)
    }

    /// Takes a chunk's next progress and says whether it changed anything. Fewer bytes than before
    /// mean the transfer started over, and nothing arrived then. A chunk's first report after it started or waited holds the bytes its partial file already
    /// had, which are in the total but didn't arrive now, so the rate doesn't count them.
    mutating func update(_ digest: Digest, _ progress: TransferProgress, at now: Date) -> Bool {
        guard let known = chunks[digest] else { return false }
        let isFirst = reported.insert(digest).inserted
        guard progress != known else { return false }
        let startedOver = progress.reused + progress.downloaded < known.reused + known.downloaded
        let found = isFirst || known.waiting != nil
        rate.moved(found ? 0 : max(progress.downloaded - known.downloaded, 0), at: now)
        chunks[digest] = progress
        if startedOver { reported.remove(digest) }
        return true
    }

    func total(at now: Date) -> TransferProgress {
        let sum = chunks.values.reduce(TransferProgress(reused: reusedLocally, toDownload: 0)) { sum, part in
            TransferProgress(
                reused: sum.reused + part.reused,
                downloaded: sum.downloaded + part.downloaded,
                toDownload: sum.toDownload + part.toDownload,
                waiting: [sum.waiting, part.waiting].compactMap { $0 }.min { $0.since < $1.since }
            )
        }
        return TransferProgress(reused: sum.reused, downloaded: sum.downloaded, toDownload: sum.toDownload, waiting: sum.waiting, bytesPerSecond: sum.waiting == nil ? rate.bytesPerSecond(at: now) : nil)
    }
}
