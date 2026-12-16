import Foundation
import PotooInterface

/// Shared files in a folder of this device.
public struct FakeSharedFiles: SharedFiles {
    public let root: URL

    public init(root: URL = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-shared-\(UUID().uuidString)", isDirectory: true)) {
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
