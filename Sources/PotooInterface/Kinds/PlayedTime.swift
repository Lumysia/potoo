import Foundation

/// The time played in one day, week or other calendar period, by the device it was played on.
public struct PlayedPeriod: Hashable, Sendable, Identifiable {
    public var start: Date
    public var byDevice: [DeviceRef: Duration]

    public var id: Date { start }
    public var played: Duration { byDevice.values.reduce(.zero, +) }

    public init(start: Date, byDevice: [DeviceRef: Duration]) {
        self.start = start
        self.byDevice = byDevice
    }
}

extension Collection where Element == PlayRecord {
    /// When the game was being played and where, earliest first and never overlapping: time played
    /// on two devices at once belongs to the one that began first.
    private var playedStretches: [(device: DeviceRef, time: DateInterval)] {
        let spans = compactMap { record in
            record.playable.flatMap { $0 < record.ended ? (device: record.device, time: DateInterval(start: $0, end: record.ended)) : nil }
        }.sorted { ($0.time.start, $0.device) < ($1.time.start, $1.device) }
        var counted = Date.distantPast
        return spans.compactMap { span in
            guard span.time.end > counted else { return nil }
            defer { counted = span.time.end }
            return (span.device, DateInterval(start: Swift.max(span.time.start, counted), end: span.time.end))
        }
    }

    /// Time from first frame to end across every session, with time played on two devices at
    /// once counted once.
    public var playTime: Duration {
        .played(playedStretches.reduce(0) { $0 + $1.time.duration })
    }

    /// The periods with play in them, latest first. A stretch that crosses into the next period
    /// counts in each for its part.
    public func playTime(by period: Calendar.Component, in calendar: Calendar) -> [PlayedPeriod] {
        var totals: [Date: [DeviceRef: TimeInterval]] = [:]
        for (device, time) in playedStretches {
            var from = time.start
            while from < time.end, let whole = calendar.dateInterval(of: period, for: from), whole.end > from {
                let to = Swift.min(whole.end, time.end)
                totals[whole.start, default: [:]][device, default: 0] += to.timeIntervalSince(from)
                from = to
            }
        }
        return totals.map { PlayedPeriod(start: $0.key, byDevice: $0.value.mapValues(Duration.played)) }.sorted { $0.start > $1.start }
    }
}

extension Duration {
    fileprivate static func played(_ seconds: TimeInterval) -> Duration {
        .milliseconds(Int64((seconds * 1000).rounded()))
    }
}
