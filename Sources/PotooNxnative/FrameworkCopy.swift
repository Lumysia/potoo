import Foundation
import PotooInterface

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A game framework loads once per file and runs one game, so every session loads its own
/// copy: an ended game's image stays behind dormant and the next one starts from fresh state.
enum FrameworkCopy {
    static func fresh(of framework: URL, in copies: URL) throws(Reason) -> URL {
        let files = FileManager.default
        try? files.removeItem(at: copies)
        let copy = copies.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent(framework.lastPathComponent, isDirectory: true)
        do {
            try files.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: framework, to: copy)
        } catch {
            throw Reason(error).with(["framework": "copy"])
        }
        return copy
    }

    /// The process environment is the game's: switches an earlier session left are dropped
    /// before this session's are set.
    static func replaceEnvironment(with environment: [String: String]) {
        for key in ProcessInfo.processInfo.environment.keys where key.hasPrefix(LaunchEnvironment.prefix) { unsetenv(key) }
        for (key, value) in environment { setenv(key, value, 1) }
    }
}
