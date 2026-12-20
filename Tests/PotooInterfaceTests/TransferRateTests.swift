import Foundation
import PotooInterface
import Testing

struct TransferRateTests {
    let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func noRateUntilTheDownloadWasWatchedForAFewSeconds() {
        var rate = TransferRate()
        rate.moved(0, at: start)
        rate.moved(5_000_000, at: start.addingTimeInterval(1))
        #expect(rate.bytesPerSecond(at: start.addingTimeInterval(1)) == nil)
        rate.moved(5_000_000, at: start.addingTimeInterval(4))
        #expect(rate.bytesPerSecond(at: start.addingTimeInterval(4)) == 2_500_000)
    }

    @Test func theRateIsThatOfTheLastSecondsNotOfTheWholeDownload() {
        var rate = TransferRate()
        rate.moved(0, at: start)
        for second in 1...20 {
            rate.moved(second <= 10 ? 10_000_000 : 1_000_000, at: start.addingTimeInterval(Double(second)))
        }
        #expect(rate.bytesPerSecond(at: start.addingTimeInterval(20)) == 1_000_000)
    }

    @Test func aDownloadThatGoesQuietFallsToZeroWithoutAnyReport() {
        var rate = TransferRate()
        rate.moved(0, at: start)
        for second in 1...5 {
            rate.moved(2_000_000, at: start.addingTimeInterval(Double(second)))
        }
        #expect(rate.bytesPerSecond(at: start.addingTimeInterval(5)) == 2_000_000)
        #expect(rate.bytesPerSecond(at: start.addingTimeInterval(9))! < 2_000_000)
        #expect(rate.bytesPerSecond(at: start.addingTimeInterval(30)) == 0)
    }

    @Test func manyReportsKeepOnlyTheWindow() {
        var rate = TransferRate()
        rate.moved(0, at: start)
        for tick in 1...6_000 {
            rate.moved(100_000, at: start.addingTimeInterval(Double(tick) / 10))
        }
        #expect(rate.bytesPerSecond(at: start.addingTimeInterval(600)) == 1_000_000)
    }
}

struct TransferProgressTests {
    @Test func timeLeftIsTheRestOverTheRecentRateRoundedUp() {
        let moving = TransferProgress(downloaded: 4_000_000_000, toDownload: 10_000_000_000, bytesPerSecond: 30_000_000)
        #expect(moving.timeLeft == .seconds(200))
        #expect(TransferProgress(downloaded: 10, toDownload: 100, bytesPerSecond: 30).timeLeft == .seconds(3))
    }

    @Test func noTimeLeftWithoutARateOrWithANoRate() {
        #expect(TransferProgress(downloaded: 1, toDownload: 10).timeLeft == nil)
        #expect(TransferProgress(downloaded: 1, toDownload: 10, bytesPerSecond: 0).timeLeft == nil)
    }
}
