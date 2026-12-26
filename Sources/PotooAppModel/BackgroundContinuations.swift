import Foundation
import PotooInterface

/// The system ends a task whose bar stands still for about half a minute, goes back or is full
/// while it still runs.
public struct BackgroundContinuations: Sendable {
    public enum Command: Hashable, Sendable {
        case submit(TitleID)
        case finish(TitleID, succeeded: Bool)
    }

    private enum Standing {
        case asked, running, ended
    }

    private struct Bar {
        var phase: Int
        var floor = 0.0
        var reached: Double
        var movedAt: ContinuousClock.Instant
        var counted: Double
        var countedAt: ContinuousClock.Instant
    }

    public static let fullWhileWorking = 0.97
    public static let longestStill: Duration = .seconds(10)
    private static let shortestWait: Duration = .seconds(600)

    private var standing: [TitleID: Standing] = [:]
    private var bars: [TitleID: Bar] = [:]

    public init() {}

    public mutating func reconcile(_ tasks: [DownloadsModel.Task], isInFront: Bool) -> [Command] {
        var commands: [Command] = []
        let working = Set(tasks.filter(\.isWorking).map(\.title))
        for title in standing.keys.sorted() where !working.contains(title) {
            if standing[title] != .ended {
                commands.append(.finish(title, succeeded: !tasks.contains { $0.title == title }))
            }
            standing[title] = nil
        }
        bars = bars.filter { working.contains($0.key) }
        if isInFront {
            let underWay = tasks.filter { $0.preparation.showsWorkGoingOn }.map(\.title)
            for title in underWay.sorted() where standing[title] == nil {
                standing[title] = .asked
                commands.append(.submit(title))
            }
        }
        return commands
    }

    public mutating func started(_ title: TitleID) -> Bool {
        guard standing[title] == .asked else { return false }
        standing[title] = .running
        return true
    }

    public mutating func ended(_ title: TitleID) {
        guard standing[title] != nil else { return }
        standing[title] = .ended
    }

    public mutating func cameBack() {
        standing = standing.filter { $0.value != .ended }
    }

    public mutating func bar(of task: DownloadsModel.Task, phaseDone: Double, at now: ContinuousClock.Instant) -> Double {
        let (phase, start, whole): (Int, Double, Double) = switch task.preparation {
        case .building: (0, 0, 0.4)
        case .downloadable, .downloading: (1, 0.4, 0.95)
        case .placing: (2, 0.95, Self.fullWhileWorking)
        case .failed: (3, Self.fullWhileWorking, Self.fullWhileWorking)
        }
        let done = start + (whole - start) * min(max(phaseDone, 0), 1)
        guard var bar = bars[task.title] else {
            bars[task.title] = Bar(phase: phase, reached: done, movedAt: now, counted: done, countedAt: now)
            return done
        }
        if phase < bar.phase {
            bar.floor = bar.reached
            bar.counted = bar.reached
            bar.countedAt = now
        }
        bar.phase = phase
        let counted = Self.placed(done, above: bar.floor)
        let end = Self.placed(whole, above: bar.floor)
        if counted > bar.counted {
            bar.counted = counted
            bar.countedAt = now
        }
        let still = now - bar.movedAt
        if counted > bar.reached {
            bar.reached = counted
            bar.movedAt = now
        } else if still >= Self.longestStill, bar.reached < end {
            let expected = max(now - bar.countedAt, Self.shortestWait)
            bar.reached += (end - bar.reached) * (still / (still + expected))
            bar.movedAt = now
        }
        bars[task.title] = bar
        return bar.reached
    }

    private static func placed(_ done: Double, above floor: Double) -> Double {
        done + floor * (1 - done / fullWhileWorking)
    }

    public func uncounted(_ title: TitleID, at now: ContinuousClock.Instant) -> Duration? {
        bars[title].map { now - $0.countedAt }
    }
}

extension InstallState.Preparation {
    var showsWorkGoingOn: Bool {
        switch self {
        case .building(let standing, _): standing != nil
        case .downloading, .placing: true
        case .downloadable, .failed: false
        }
    }
}
