import Foundation
import PotooInterface

/// Ended early by the player or the system, a continuation isn't asked for again until that work is
/// over and another begins.
public struct BackgroundContinuations: Sendable {
    public enum Command: Hashable, Sendable {
        case submit(TitleID)
        case finish(TitleID, succeeded: Bool)
    }

    private enum Standing {
        case asked, running, ended
    }

    private var standing: [TitleID: Standing] = [:]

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
        if isInFront {
            for title in working.sorted() where standing[title] == nil {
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
}
