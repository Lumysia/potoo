import Foundation
import PotooInterface

/// Waits for memory that is given back lazily: a game's image leaves its GPU pages to the
/// system, which takes them over the next seconds, and the next game's image needs them free.
struct MemorySettle: Sendable {
    var interval: Duration = .milliseconds(500)
    var cap: Duration = .seconds(5)

    /// Reads the available memory, then again every `interval` until a reading is no higher
    /// than the one before, or `cap` has passed. Returns the readings it took.
    @discardableResult
    func wait(reading: @Sendable () -> Int, sleep: @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }, log: Log = Log("launch")) async -> [Int] {
        var readings = [reading()]
        var waited = Duration.zero
        var settled = false
        while !settled && waited < cap {
            await sleep(interval)
            waited += interval
            readings.append(reading())
            settled = readings[readings.count - 1] <= readings[readings.count - 2]
        }
        log.note("memory before the next game available-mb=\(readings.map { String($0 / 1_048_576) }.joined(separator: ",")) waited-ms=\(waited.milliseconds) \(settled ? "settled" : "capped")")
        return readings
    }
}
