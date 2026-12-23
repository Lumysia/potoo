import BurrowCore
import Foundation

/// Only bytes that arrived while the fetch ran count, over only the time it ran, so earlier runs,
/// cable writes and waits stay out.
struct TransferMeter {
    private(set) var resumed: UInt64 = 0
    private(set) var fetched: UInt64 = 0
    private(set) var running = Duration.zero
    private var started = false
    private var last: (downloaded: UInt64, at: ContinuousClock.Instant)?

    mutating func saw(_ progress: FileProgress, at moment: ContinuousClock.Instant) {
        if let last {
            fetched += progress.downloaded - min(last.downloaded, progress.downloaded)
            running += moment - last.at
        }
        guard case .running = progress.state else {
            last = nil
            return
        }
        if !started {
            started = true
            resumed = progress.downloaded
        }
        last = (progress.downloaded, moment)
    }

    var logged: String {
        let seconds = running / .seconds(1)
        let speed = seconds > 0 ? Int(Double(fetched) / 1e6 / seconds) : 0
        return "resumed=\(resumed) fetched=\(fetched) moving-ms=\(running.milliseconds) mbps=\(speed)"
    }
}
