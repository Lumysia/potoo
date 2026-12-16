#if canImport(Darwin)
import Foundation
import PotooInterface

/// Reading and writing inside the app's iCloud container: what is there, whether it is on this
/// device yet, and file coordination with the system's sync.
enum CloudFiles {
    /// The Documents folder of the container, nil when the account has no iCloud. `container` is
    /// the container's identifier; nil takes the app's first one.
    static func documents(in container: String?) async -> URL? {
        guard FileManager.default.ubiquityIdentityToken != nil else { return nil }
        let root = await Task.detached { FileManager.default.url(forUbiquityContainerIdentifier: container) }.value
        return root?.appendingPathComponent("Documents", isDirectory: true)
    }

    /// Makes sure every one of `files` is on this device (the cloud may keep only placeholders).
    static func bringDown(_ files: [URL]) throws(Reason) {
        for file in files where !isCurrent(file) {
            do {
                try FileManager.default.startDownloadingUbiquitousItem(at: file)
            } catch {
                throw Reason.cloudUnavailable.with(["step": "download"])
            }
        }
        for file in files where !isCurrent(file) {
            try coordinated(reading: file) { _ in }
        }
    }

    static func files(under folder: URL) -> [URL] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .ubiquitousItemDownloadingStatusKey]) else { return [] }
        return walker.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    static func isCurrent(_ file: URL) -> Bool {
        let status = try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
        return status == nil || status == .current
    }

    static func coordinated(reading url: URL, _ body: (URL) throws -> Void) throws(Reason) {
        var failure: NSError?
        var thrown: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { url in
            do { try body(url) } catch { thrown = error }
        }
        if let failure { throw Reason.cloudUnavailable.with(["step": "read", "code": String(failure.code)]) }
        if let thrown { throw Reason(thrown) }
    }

    static func coordinated(writing url: URL, options: NSFileCoordinator.WritingOptions = [], _ body: (URL) throws -> Void) throws(Reason) {
        var failure: NSError?
        var thrown: (any Error)?
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &failure) { url in
            do { try body(url) } catch { thrown = error }
        }
        if let failure { throw Reason.cloudUnavailable.with(["step": "write", "code": String(failure.code)]) }
        if let thrown { throw Reason(thrown) }
    }
}
#endif
