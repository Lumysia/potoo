#if os(macOS)
import AppKit
#else
import Foundation
#endif

public enum DriveChanges {
    public static func stream() -> AsyncStream<Void> {
        #if os(macOS)
        AsyncStream { continuation in
            let center = NSWorkspace.shared.notificationCenter
            nonisolated(unsafe) let observers = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification].map { name in
                center.addObserver(forName: name, object: nil, queue: nil) { _ in continuation.yield() }
            }
            continuation.onTermination = { _ in
                for observer in observers { center.removeObserver(observer) }
            }
        }
        #else
        AsyncStream { _ in }
        #endif
    }
}
