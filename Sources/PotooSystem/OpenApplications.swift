#if os(macOS)
import AppKit
#else
import Foundation
#endif

/// The apps open on this Mac, whoever started them. Only a Mac shows a process the other apps;
/// elsewhere the stream stays silent.
public enum OpenApplications {
    /// Their bundles, now and each time one opens or quits.
    public static func stream() -> AsyncStream<[URL]> {
        #if os(macOS)
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let observation = NSWorkspace.shared.observe(\.runningApplications, options: .initial) { workspace, _ in
                continuation.yield(workspace.runningApplications.compactMap(\.bundleURL))
            }
            continuation.onTermination = { _ in observation.invalidate() }
        }
        #else
        AsyncStream { _ in }
        #endif
    }
}
