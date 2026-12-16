#if os(iOS)
import UIKit
#endif

/// Time for a photo or video just sent to reach its readers. Burrow hands a file over from the
/// device that sent it, so an iPhone or iPad that leaves the app right after posting would take
/// the file with it; the app asks the system for its short stretch of background time, enough
/// for friends who are online to fetch it. A Mac keeps running and needs nothing.
@MainActor enum ServingWindow {
    #if os(iOS)
    private static let length: Duration = .seconds(180)
    private static var task = UIBackgroundTaskIdentifier.invalid
    private static var closing: Task<Void, Never>?

    static func open() {
        closing?.cancel()
        if task == .invalid {
            task = UIApplication.shared.beginBackgroundTask(withName: "serve sent media") { close() }
        }
        closing = Task {
            try? await Task.sleep(for: length)
            if !Task.isCancelled { close() }
        }
    }

    private static func close() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
    #else
    static func open() {}
    #endif
}
