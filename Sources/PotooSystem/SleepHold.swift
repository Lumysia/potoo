import Foundation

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
