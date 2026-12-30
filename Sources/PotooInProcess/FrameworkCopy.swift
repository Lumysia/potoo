import Foundation
import PotooInterface

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

package enum FrameworkCopy {
    package static func fresh(of framework: URL, in copies: URL) throws(Reason) -> URL {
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

    package static func replaceEnvironment(_ prefix: String, with environment: [String: String]) {
        for key in ProcessInfo.processInfo.environment.keys where key.hasPrefix(prefix) { unsetenv(key) }
        for (key, value) in environment { setenv(key, value, 1) }
    }
}
