import Foundation

public final class SleepHold: @unchecked Sendable {
    private let reason: String
    private let allowsSleep: Bool
    private let lock = NSLock()
    #if os(macOS)
    private var activity: (any NSObjectProtocol)?
    #endif

    /// With `allowsSleep` the Mac still sleeps when it is idle; the app only isn't slowed down.
    public init(reason: String, allowsSleep: Bool = false) {
        self.reason = reason
        self.allowsSleep = allowsSleep
    }

    deinit {
        set(false)
    }

    public func set(_ held: Bool) {
        #if os(macOS)
        lock.withLock {
            switch (held, activity) {
            case (true, nil): activity = ProcessInfo.processInfo.beginActivity(options: allowsSleep ? .userInitiatedAllowingIdleSystemSleep : .userInitiated, reason: reason)
            case (false, let current?):
                ProcessInfo.processInfo.endActivity(current)
                activity = nil
            default: break
            }
        }
        #endif
    }
}
