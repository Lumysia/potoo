import Foundation
#if canImport(AppKit)
import AppKit
#endif

package enum GameProcess {
    package static func cause(of error: any Error) -> String {
        let error = error as NSError, cause = error.userInfo[NSUnderlyingErrorKey] as? NSError ?? error
        return "\(cause.domain) \(cause.code)"
    }

    package static func bringForward(_ pid: Int32?) async -> Bool {
        #if canImport(AppKit)
        guard let pid else { return false }
        return await MainActor.run { game(startedBy: pid)?.activate(from: NSRunningApplication.current, options: []) ?? false }
        #else
        return false
        #endif
    }

    package static func quit(_ pid: Int32) async -> Bool {
        #if canImport(AppKit)
        return await MainActor.run { game(startedBy: pid)?.terminate() ?? false }
        #else
        return false
        #endif
    }

    #if canImport(AppKit)
    /// The process whose windows are the game's: `pid` or one it started.
    static func shown(by pid: Int32) async -> Int32? {
        await MainActor.run { game(startedBy: pid)?.processIdentifier }
    }

    @MainActor private static func game(startedBy pid: Int32) -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications
        return apps.first { $0.processIdentifier == pid } ?? apps.first { descends($0.processIdentifier, from: pid) }
    }

    private nonisolated static func descends(_ pid: Int32, from ancestor: Int32) -> Bool {
        var current = pid
        for _ in 0..<8 {
            guard let parent = parent(of: current), parent > 1 else { return false }
            if parent == ancestor { return true }
            current = parent
        }
        return false
    }

    private nonisolated static func parent(of pid: Int32) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, u_int(name.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }
    #endif
}
