import Foundation
import PotooInterface

/// Which games the system is asked to keep Potoo running for while the player looks elsewhere.
/// A game is asked for once, when its work is going on and Potoo is in front, and the ask ends
/// with the work. When the system or the player ends it sooner, it isn't asked again until that
/// work is over and another begins: the player said stop, or the system had no room.
public struct BackgroundContinuations: Sendable {
    public enum Command: Hashable, Sendable {
        case submit(TitleID)
        /// The work is over; `succeeded` is false when it stopped on a failure.
        case finish(TitleID, succeeded: Bool)
    }

    private enum Standing {
        case asked, running, ended
    }

    private var standing: [TitleID: Standing] = [:]

    public init() {}

    /// What to tell the system so its continuations match `tasks`, given whether Potoo is in front.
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

    /// The system started the continuation; false when the work is already over and the
    /// continuation has to end at once.
    public mutating func started(_ title: TitleID) -> Bool {
        guard standing[title] == .asked else { return false }
        standing[title] = .running
        return true
    }

    /// The system ended a continuation, or never took it.
    public mutating func ended(_ title: TitleID) {
        guard standing[title] != nil else { return }
        standing[title] = .ended
    }
}
