import Foundation
import PotooInterface
import Testing

@testable import PotooInstall

struct DownloadRateTests {
    let start = Date(timeIntervalSince1970: 1_000_000)
    let first: Digest = "sha256:a1"
    let second: Digest = "sha256:b2"

    func progress(_ downloaded: Int64, of size: Int64 = 10_000_000_000, waiting: TransferWait? = nil) -> TransferProgress {
        TransferProgress(downloaded: downloaded, toDownload: size, waiting: waiting)
    }

    func download() -> DownloadProgress {
        DownloadProgress(reusedLocally: 0, chunks: [first: TransferProgress(toDownload: 10_000_000_000), second: TransferProgress(toDownload: 10_000_000_000)], startedAt: start)
    }

    @Test func theBytesAPartialFileAlreadyHeldAreNotSpeed() {
        var download = download()
        _ = download.update(first, progress(0, waiting: TransferWait(.source, since: start)), at: start)
        _ = download.update(first, progress(6_000_000_000), at: start.addingTimeInterval(1))
        for second in 2...5 {
            _ = download.update(first, progress(6_000_000_000 + Int64(second - 1) * 20_000_000), at: start.addingTimeInterval(Double(second)))
        }
        let total = download.total(at: start.addingTimeInterval(5))
        #expect(total.downloaded == 6_080_000_000)
        #expect(total.bytesPerSecond == 16_000_000)
    }

    @Test func aChunkThatStartsAfterAnotherKeepsTheRateGoing() {
        var download = download()
        _ = download.update(first, progress(0, waiting: TransferWait(.source, since: start)), at: start)
        _ = download.update(first, progress(0), at: start)
        _ = download.update(first, progress(10_000_000_000), at: start.addingTimeInterval(4))
        _ = download.update(second, progress(0, waiting: TransferWait(.source, since: start.addingTimeInterval(4))), at: start.addingTimeInterval(4))
        _ = download.update(second, progress(0), at: start.addingTimeInterval(4))
        _ = download.update(second, progress(1_000_000_000), at: start.addingTimeInterval(5))
        let total = download.total(at: start.addingTimeInterval(5))
        #expect(total.bytesPerSecond.map { $0 > 1_000_000_000 } == true)
    }

    @Test func aTransferThatWaitsShowsNoRate() {
        var download = download()
        _ = download.update(first, progress(0), at: start)
        _ = download.update(first, progress(100_000_000), at: start.addingTimeInterval(4))
        #expect(download.total(at: start.addingTimeInterval(5)).bytesPerSecond != nil)
        _ = download.update(first, progress(100_000_000, waiting: TransferWait(.source, since: start.addingTimeInterval(5))), at: start.addingTimeInterval(5))
        #expect(download.total(at: start.addingTimeInterval(6)).bytesPerSecond == nil)
    }

    @Test func aReportOlderThanWhatIsKnownChangesNothing() {
        var download = download()
        let accepted = download.update(first, progress(500), at: start)
        let refused = download.update(first, progress(400), at: start.addingTimeInterval(1))
        #expect(accepted && !refused)
        #expect(download.total(at: start.addingTimeInterval(1)).downloaded == 500)
    }
}
