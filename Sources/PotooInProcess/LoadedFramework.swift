#if canImport(Darwin)
import Darwin
import Foundation
import PotooInterface

package struct LoadedFramework: @unchecked Sendable {
    private let image: UnsafeMutableRawPointer

    package init(_ binary: URL) throws(Reason) {
        guard let image = dlopen(binary.path, RTLD_NOW | RTLD_LOCAL) else {
            let failure = dlerror().map { String(cString: $0) } ?? "dlopen"
            Log("framework").problem("phase=load error=\(failure)")
            throw (failure.contains("code signature") ? Reason.signingFailed : .launchFailed).with(["error": Self.short(failure, without: binary)])
        }
        self.image = image
    }

    /// The loader repeats its words for each of the many names a file has on the system.
    static func short(_ failure: String, without binary: URL) -> String {
        let name = binary.lastPathComponent
        let words = failure.replacing("/private" + binary.path, with: name).replacing(binary.path, with: name)
        guard let first = words.range(of: "tried: "), let end = words.range(of: "), '", range: first.upperBound..<words.endIndex) else { return words }
        return String(words[..<end.lowerBound]) + ")"
    }

    package func optional<T>(_ name: String, as type: T.Type) -> T? {
        dlsym(image, name).map { unsafeBitCast($0, to: type) }
    }

    package func symbol<T>(_ name: String, as type: T.Type) throws(Reason) -> T {
        guard let found = optional(name, as: type) else { throw Reason.needsNewerApp.with(["framework-symbol": name]) }
        return found
    }
}
#endif
