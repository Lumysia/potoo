import Foundation
import PotooInterface
import Synchronization

public final class FakeSharedFiles: SharedFiles {
    public let root: URL
    private let isBehind = Mutex(false)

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

    public func folderToChange(_ name: String) async throws(Reason) -> URL {
        guard !isBehind.withLock({ $0 }) else { throw .cloudUnavailable }
        return try await folder(name)
    }

    public func fallBehind() {
        isBehind.withLock { $0 = true }
    }
}
