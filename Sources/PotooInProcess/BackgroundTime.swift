#if os(iOS)
import UIKit

/// About half a minute the system leaves the app running after the player left it.
@MainActor package final class BackgroundTime {
    private var task = UIBackgroundTaskIdentifier.invalid

    package init(_ name: String) {
        task = UIApplication.shared.beginBackgroundTask(withName: name) { self.end() }
    }

    package func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
#endif
