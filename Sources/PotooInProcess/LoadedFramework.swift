#if canImport(Darwin)
import Darwin
import Foundation
import PotooInterface

package struct LoadedFramework: @unchecked Sendable {
    private let image: UnsafeMutableRawPointer

    package init(_ binary: URL) throws(Reason) {
        guard let image = dlopen(binary.path, RTLD_NOW | RTLD_LOCAL) else {
            let failure = dlerror().map { String(cString: $0) } ?? "dlopen"
            throw (failure.contains("code signature") ? Reason.signingFailed : .launchFailed).with(["framework": failure])
        }
        self.image = image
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
