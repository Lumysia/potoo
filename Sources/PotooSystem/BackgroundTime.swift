#if os(iOS)
import UIKit

/// About half a minute the system leaves the app running after the player left it.
@MainActor public final class BackgroundTime {
    private var task = UIBackgroundTaskIdentifier.invalid

    public init(_ name: String) {
        task = UIApplication.shared.beginBackgroundTask(withName: name) { self.end() }
    }

    public func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
#else
@MainActor public final class BackgroundTime {
    public init(_ name: String) {}

    public func end() {}
}
#endif
