import Foundation
import PotooInterface

/// Ended early by the player or the system, a continuation isn't asked for again until that work is
/// over and another begins. One is asked for only once the work shows itself going on, so a
/// preparation picked up from an earlier run whose failure is already decided never gets one only to
/// end it as failed. Its bar runs once across the build, the download and the layout, never goes
/// back and stays short of full until the work is done, since the system ends a task that looks
/// stalled or finished while it still runs.
public struct BackgroundContinuations: Sendable {
    public enum Command: Hashable, Sendable {
        case submit(TitleID)
        case finish(TitleID, succeeded: Bool)
    }

    private enum Standing {
        case asked, running, ended
    }

    public static let fullWhileWorking = 0.97

    private var standing: [TitleID: Standing] = [:]
    private var reached: [TitleID: Double] = [:]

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
        reached = reached.filter { working.contains($0.key) }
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

    /// How far along the system's bar for `task` is, given how far its current phase is.
    public mutating func bar(of task: DownloadsModel.Task, phaseDone: Double) -> Double {
        let (start, end): (Double, Double) = switch task.preparation {
        case .building: (0, 0.4)
        case .downloadable, .downloading: (0.4, 0.95)
        case .placing, .failed: (Self.fullWhileWorking, Self.fullWhileWorking)
        }
        let here = start + (end - start) * min(max(phaseDone, 0), 1)
        let bar = min(max(here, reached[task.title] ?? 0), Self.fullWhileWorking)
        reached[task.title] = bar
        return bar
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
