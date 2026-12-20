import Foundation

/// How fast bytes have been arriving lately, from the bytes counted over the last seconds. A
/// recent window, not the average since the start, so a download that slows down or goes on
/// after a wait says so within seconds, and nothing resets it but the download itself.
public struct TransferRate: Hashable, Sendable {
    /// How far back the rate looks.
    public static let window: TimeInterval = 10
    /// How long a download must have been watched before it is given a rate.
    public static let minimumSpan: TimeInterval = 3

    private struct Sample: Hashable, Sendable {
        var at: Date
        var counted: Int64
    }

    private var samples: [Sample] = []

    public init() {}

    /// Counts `bytes` that arrived by `now`; zero starts the watch. Bytes a transfer found
    /// already there when it went on are not counted, since they didn't arrive.
    public mutating func moved(_ bytes: Int64, at now: Date) {
        samples.append(Sample(at: now, counted: (samples.last?.counted ?? 0) + max(bytes, 0)))
        let cutoff = now.addingTimeInterval(-Self.window)
        if let inside = samples.firstIndex(where: { $0.at > cutoff }), inside > 1 {
            samples.removeFirst(inside - 1)
        }
    }

    /// Bytes per second over the window ending at `now`, or nil while too little has been
    /// watched. It falls to zero by itself when nothing arrives.
    public func bytesPerSecond(at now: Date) -> Int64? {
        guard let latest = samples.last else { return nil }
        let cutoff = now.addingTimeInterval(-Self.window)
        let anchor = samples.last { $0.at <= cutoff } ?? samples[0]
        let span = now.timeIntervalSince(anchor.at)
        guard span >= Self.minimumSpan else { return nil }
        return Int64(Double(latest.counted - anchor.counted) / span)
    }
}
