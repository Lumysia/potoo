#if canImport(AppKit)
import AppKit
#endif

enum GameProcess {
    static func bringForward(_ pid: Int32?) async -> Bool {
        #if canImport(AppKit)
        guard let pid else { return false }
        return await MainActor.run {
            guard let game = NSRunningApplication(processIdentifier: pid) else { return false }
            return game.activate(from: NSRunningApplication.current, options: [])
        }
        #else
        return false
        #endif
    }
}
