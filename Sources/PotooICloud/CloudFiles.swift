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

    /// Makes sure every one of `files` is on this device (the cloud may keep only placeholders, and
    /// with Optimise Mac Storage the system evicts files by itself at any time), waiting up to
    /// `patience` for the download and failing at once when the system says it failed.
    static func bringDown(_ files: [URL], patience: Duration = .seconds(60)) async throws(Reason) {
        var waiting = files.filter { !isCurrent($0) }
        guard !waiting.isEmpty else { return }
        for file in waiting {
            do {
                try FileManager.default.startDownloadingUbiquitousItem(at: file)
            } catch {
                throw Reason.cloudUnavailable.with(["step": "download", "code": String((error as NSError).code)])
            }
        }
        let deadline = ContinuousClock.now + patience
        while true {
            waiting = waiting.filter { !isCurrent($0) }
            if waiting.isEmpty { break }
            if let failed = waiting.compactMap({ downloadError(of: $0) }).first {
                throw Reason.cloudUnavailable.with(["step": "download", "code": String(failed.code)])
            }
            guard ContinuousClock.now < deadline else { throw Reason.cloudUnavailable.with(["step": "download", "why": "timeout"]) }
            do {
                try await Task.sleep(for: .milliseconds(200))
            } catch {
                throw Reason(error)
            }
        }
        for file in files {
            try coordinated(reading: file) { _ in }
        }
    }

    static func files(under folder: URL) -> [URL] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .ubiquitousItemDownloadingStatusKey]) else { return [] }
        return walker.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    static func isCurrent(_ file: URL) -> Bool {
        var file = file
        file.removeAllCachedResourceValues()
        if let status = try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus {
            return status == .current
        }
        return !isDataless(file)
    }

    static func isDataless(_ file: URL) -> Bool {
        var info = stat()
        guard lstat(file.path, &info) == 0 else { return false }
        return info.st_flags & UInt32(SF_DATALESS) != 0
    }

    static func downloadError(of file: URL) -> NSError? {
        var file = file
        file.removeAllCachedResourceValues()
        return (try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingErrorKey]).ubiquitousItemDownloadingError) as NSError?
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
