#if os(macOS)
import AppKit
#else
import Foundation
#endif

public enum OpenApplications {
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
