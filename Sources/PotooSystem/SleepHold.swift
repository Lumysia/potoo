import Foundation

/// Keeps a Mac from going to sleep for being idle, and from slowing the process down for being
/// out of sight, for as long as it is held. Does nothing where nothing sleeps for being idle.
public final class SleepHold: @unchecked Sendable {
    private let reason: String
    private let lock = NSLock()
    #if os(macOS)
    private var activity: (any NSObjectProtocol)?
    #endif

    public init(reason: String) {
        self.reason = reason
    }

    deinit {
        set(false)
    }

    /// Whether the hold is in place; setting what it already is changes nothing.
    public func set(_ held: Bool) {
        #if os(macOS)
        lock.withLock {
            switch (held, activity) {
            case (true, nil): activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: reason)
            case (false, let current?):
                ProcessInfo.processInfo.endActivity(current)
                activity = nil
            default: break
            }
        }
        #endif
    }
}
