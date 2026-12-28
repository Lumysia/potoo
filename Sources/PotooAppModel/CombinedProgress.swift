import Foundation
import PotooInterface

/// How far everything being prepared is, as one number that only grows until all of it is done.
///
/// Work is counted in seconds: the host's time left for a build, waiting ones included, and what
/// is still to come over the network at the last speed seen. Each time work gets done, the share
/// of the way that is left shrinks as the work left did. So a game that joins, or an estimate that
/// turns out wrong, changes how fast the number moves and never where it stands.
struct CombinedProgress: Sendable {
    private struct Item {
        var left: Double
        var isMoving: Bool
        var changedAt: ContinuousClock.Instant
    }

    private struct Outlook {
        var left: Double
        /// What was done before this was first seen moving; nil while it waits for its turn.
        var done: Double?
    }

    static let placing = 5.0
    static let assumedBytesPerSecond = 10_000_000.0
    /// Reports come every second or two; over a longer silence nobody knows how much was worked.
    private static let reporting = 10.0
    private static let fullestFirst = 0.95

    private(set) var fraction: Double?
    private var items: [TitleID: Item] = [:]
    private var assumed: [TitleID: Double] = [:]
    /// What a build nobody can tell the time of is taken for: the mean of the others.
    private var typical: Double?
    private var bytesPerSecond = Self.assumedBytesPerSecond

    /// `finished` holds the games whose new build is in; one that is gone without being in there
    /// was stopped, and its work leaves the total without counting as done.
    mutating func follow(_ tasks: [DownloadsModel.Task], finished: Set<TitleID> = [], at now: ContinuousClock.Instant) {
        let working = tasks.filter(\.isWorking)
        guard !working.isEmpty else {
            (fraction, items, assumed, typical) = (nil, [:], [:], nil)
            return
        }
        for case .downloading(let transfer) in working.map(\.preparation) {
            if let speed = transfer.bytesPerSecond, speed > 0 { bytesPerSecond = Double(speed) }
        }
        let titles = Set(working.map(\.title))
        var done = 0.0
        for title in finished.subtracting(titles) { done += items[title]?.left ?? assumed[title] ?? 0 }
        items = items.filter { titles.contains($0.key) }

        var unknown: [TitleID] = []
        for task in working {
            guard let outlook = outlook(of: task) else {
                if items[task.title] == nil { unknown.append(task.title) }
                continue
            }
            done += take(outlook, of: task.title, at: now)
        }
        let known = items.values.reduce(0) { $0 + $1.left }
        if !items.isEmpty { typical = known / Double(items.count) }
        guard let typical else { return }
        assumed = Dictionary(uniqueKeysWithValues: unknown.map { ($0, typical) })
        let left = known + assumed.values.reduce(0, +)
        fraction = 1 - (1 - (fraction ?? 0)) * left / (left + done)
    }

    private mutating func take(_ outlook: Outlook, of title: TitleID, at now: ContinuousClock.Instant) -> Double {
        let last = items[title]
        let isMoving = outlook.done != nil
        guard last?.left != outlook.left || last?.isMoving != isMoving else { return 0 }
        items[title] = Item(left: outlook.left, isMoving: isMoving, changedAt: now)
        guard let before = outlook.done else { return 0 }
        guard let last, last.isMoving else { return before }
        let time = (now - last.changedAt) / .seconds(1)
        return time <= Self.reporting ? time : min(max(last.left - outlook.left, 0), time)
    }

    private func outlook(of task: DownloadsModel.Task) -> Outlook? {
        let download = Double(task.expectedDownload ?? 0) / bytesPerSecond
        switch task.preparation {
        case .building(.queued(_, let remaining?), _):
            return Outlook(left: remaining / .seconds(1) + download + Self.placing)
        case .building(.running(let progress), _):
            guard let remaining = progress.remaining else { return nil }
            let left = remaining / .seconds(1), share = min(max(progress.overall ?? 0, 0), Self.fullestFirst)
            return Outlook(left: left + download + Self.placing, done: left * share / (1 - share))
        case .building, .failed:
            return nil
        case .downloadable:
            return Outlook(left: download + Self.placing, done: 0)
        case .downloading(let transfer):
            let left = transfer.timeLeft.map { $0 / .seconds(1) } ?? Double(transfer.remaining) / bytesPerSecond
            return Outlook(left: left + Self.placing, done: Double(transfer.downloaded) / bytesPerSecond)
        case .placing:
            return Outlook(left: Self.placing, done: 0)
        }
    }
}
