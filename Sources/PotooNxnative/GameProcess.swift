#if canImport(AppKit)
import AppKit
#endif

enum GameProcess {
    static func bringForward(_ pid: Int32?) async -> Bool {
        #if canImport(AppKit)
        guard let pid else { return false }
        return await MainActor.run {
            let apps = NSWorkspace.shared.runningApplications
            let game = apps.first { $0.processIdentifier == pid } ?? apps.first { descends($0.processIdentifier, from: pid) }
            guard let game else { return false }
            return game.activate(from: NSRunningApplication.current, options: [])
        }
        #else
        return false
        #endif
    }

    #if canImport(AppKit)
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
