import Darwin
import Foundation
import PotooInterface

/// Logs when the first screen and the games on it showed. The system may start the process long
/// before the player opens Potoo, so both times are written.
enum StartupMarks {
    enum Mark: String {
        case screen = "first-screen"
        case games = "games-shown"
    }

    private static var begun = ContinuousClock.now
    private static var logged: Set<Mark> = []

    static func begin() {
        begun = .now
    }

    static func reached(_ mark: Mark) {
        guard logged.insert(mark).inserted else { return }
        let process = processStart.map { " process-ms=\(Int(Date().timeIntervalSince($0) * 1000))" } ?? ""
        Log("startup").note("step=\(mark.rawValue) ms=\((ContinuousClock.now - begun).milliseconds)\(process)")
    }

    private static var processStart: Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, u_int(name.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let start = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000)
    }
}
