import Foundation
import PotooInterface
import Synchronization

public final class FakeSharedFiles: SharedFiles {
    public let root: URL
    private let isBehind = Mutex(false)
    private let failure: Reason?

    /// `failure` is what every folder fails with, as when iCloud lets none be made.
    public init(root: URL = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-shared-\(UUID().uuidString)", isDirectory: true), failure: Reason? = nil) {
        self.root = root
        self.failure = failure
    }

    public func folder(_ name: String) async throws(Reason) -> URL {
        if let failure { throw failure }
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
