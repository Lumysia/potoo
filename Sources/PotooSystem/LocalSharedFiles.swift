import Foundation
import PotooInterface

/// Shared files kept on this device alone, for a device without a cloud to share them through.
public struct LocalSharedFiles: SharedFiles {
    private let root: URL

    public init(root: URL) {
        self.root = root
    }

    public func folder(_ name: String) async throws(Reason) -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        return folder
    }
}
