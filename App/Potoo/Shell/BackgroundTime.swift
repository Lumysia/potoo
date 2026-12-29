#if os(iOS)
import UIKit

@MainActor final class BackgroundTime {
    private var task = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        task = UIApplication.shared.beginBackgroundTask(withName: name) { self.end() }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
#else
@MainActor final class BackgroundTime {
    init(_ name: String) {}

    func end() {}
}
#endif
