import Foundation

/// How often something is looked for by itself: a new version of a Mac app, or of the engines a
/// build host builds with.
public enum UpdateFrequency: String, Codable, Hashable, Sendable, CaseIterable {
    case daily, weekly
    /// Only when a person asks for it.
    case manually

    /// The time between two looks; nil when only a person makes one.
    public var interval: TimeInterval? {
        switch self {
        case .daily: 24 * 3600
        case .weekly: 7 * 24 * 3600
        case .manually: nil
        }
    }

    /// The choice nearest to a time between two looks.
    public init(every interval: TimeInterval) {
        self = interval < 4 * 24 * 3600 ? .daily : .weekly
    }
}

/// How a build host's look for newer engines stands.
public struct EngineCheck: Codable, Hashable, Sendable {
    /// Since when every engine that is on has been asked about; nil until each was once.
    public var last: Date?
    /// Why the latest look didn't reach one of them.
    public var problem: Reason?

    public init(last: Date? = nil, problem: Reason? = nil) {
        self.last = last
        self.problem = problem
    }
}
