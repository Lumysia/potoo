import Foundation
import PotooInterface

package enum RelativePath {
    package static func resolve(_ path: String, in root: URL) throws(Reason) -> URL {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard !path.hasPrefix("/"), !parts.isEmpty, !parts.contains(where: { $0 == ".." || $0 == "." }) else {
            throw Reason.malformed.with(["path": path])
        }
        var url = root
        for part in parts {
            if let kind = try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType, kind == .typeSymbolicLink {
                throw Reason.malformed.with(["path": path])
            }
            url = url.appendingPathComponent(String(part))
        }
        return url
    }
}
