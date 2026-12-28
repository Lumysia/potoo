import Foundation
import PotooInterface
import PotooTestSupport
import Synchronization

public final class FakeSharedFiles: SharedFiles {
    private let temporary = TemporaryFolder("potoo-shared")
    public var root: URL { temporary.url }
    private let isBehind = Mutex(false)
    private let failure: Reason?

    public init(failure: Reason? = nil) {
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
