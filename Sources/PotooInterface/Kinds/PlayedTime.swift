import Foundation

/// The time played in one day, week or other calendar period.
public struct PlayedPeriod: Hashable, Sendable, Identifiable {
    public var start: Date
    public var played: Duration

    public var id: Date { start }

    public init(start: Date, played: Duration) {
        self.start = start
        self.played = played
    }
}

extension Collection where Element == PlayRecord {
    /// When the game was being played, earliest first, with sessions that overlap on two devices
    /// joined into one stretch.
    public var playedStretches: [DateInterval] {
        let spans = compactMap { record in
            record.playable.flatMap { $0 < record.ended ? DateInterval(start: $0, end: record.ended) : nil }
        }.sorted { $0.start < $1.start }
        return spans.reduce(into: []) { stretches, span in
            if let last = stretches.last, span.start <= last.end {
                stretches[stretches.count - 1].end = Swift.max(last.end, span.end)
            } else {
                stretches.append(span)
            }
        }
    }

    /// Time from first frame to end across every session, with time played on two devices at
    /// once counted once.
    public var playTime: Duration {
        .played(playedStretches.reduce(0) { $0 + $1.duration })
    }

    /// The periods with play in them, latest first. A stretch that crosses into the next period
    /// counts in each for its part.
    public func playTime(by period: Calendar.Component, in calendar: Calendar) -> [PlayedPeriod] {
        var totals: [Date: TimeInterval] = [:]
        for stretch in playedStretches {
            var from = stretch.start
            while from < stretch.end, let whole = calendar.dateInterval(of: period, for: from), whole.end > from {
                let to = Swift.min(whole.end, stretch.end)
                totals[whole.start, default: 0] += to.timeIntervalSince(from)
                from = to
            }
        }
        return totals.map { PlayedPeriod(start: $0.key, played: .played($0.value)) }.sorted { $0.start > $1.start }
    }
}

extension Duration {
    fileprivate static func played(_ seconds: TimeInterval) -> Duration {
        .milliseconds(Int64((seconds * 1000).rounded()))
    }
}
