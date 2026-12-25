#if canImport(Darwin)
import Foundation
import PotooInterface

enum CloudFiles {
    static func documents(in container: String?) async -> URL? {
        guard FileManager.default.ubiquityIdentityToken != nil else { return nil }
        let root = await Task.detached { FileManager.default.url(forUbiquityContainerIdentifier: container) }.value
        return root?.appendingPathComponent("Documents", isDirectory: true)
    }

    static func bringDown(_ files: [URL], patience: Duration = .seconds(60)) async throws(Reason) {
        let waiting = files.filter { !isCurrent($0) }
        guard !waiting.isEmpty else { return }
        for file in waiting { try startDownload(of: file) }
        guard try await downloaded(waiting, patience: patience, when: isCurrent) else {
            throw Reason.cloudUnavailable.with(["step": "download", "why": "timeout"])
        }
        for file in files {
            try coordinated(reading: file) { _ in }
        }
    }

    static func bringHere(_ files: [URL], patience: Duration) async -> Bool {
        for file in files where !isCurrent(file) { try? startDownload(of: file) }
        return (try? await downloaded(files.filter { !isHere($0) }, patience: patience, when: isHere)) ?? false
    }

    private static func startDownload(of file: URL) throws(Reason) {
        do {
            try FileManager.default.startDownloadingUbiquitousItem(at: file)
        } catch {
            throw Reason.cloudUnavailable.with(["step": "download", "code": String((error as NSError).code)])
        }
    }

    private static func downloaded(_ files: [URL], patience: Duration, when isReady: (URL) -> Bool) async throws(Reason) -> Bool {
        guard !files.isEmpty else { return true }
        do {
            return try await Arrival.wait(for: arrivals(of: files), patience: patience) {
                let waiting = files.filter { !isReady($0) }
                if let failed = waiting.compactMap({ downloadError(of: $0) }).first {
                    throw Reason.cloudUnavailable.with(["step": "download", "code": String(failed.code)])
                }
                return waiting.isEmpty
            }
        } catch {
            throw Reason(error)
        }
    }

    private static func arrivals(of files: [URL]) -> AsyncStream<Void> {
        AsyncStream { continuation in
            let watch = Task {
                for await _ in CloudWatch.changes() { continuation.yield() }
            }
            nonisolated(unsafe) let coordinator = NSFileCoordinator()
            coordinator.coordinate(with: files.map { .readingIntent(with: $0) }, queue: OperationQueue()) { _ in continuation.yield() }
            continuation.onTermination = { _ in
                watch.cancel()
                coordinator.cancel()
            }
        }
    }

    static func files(under folder: URL) -> [URL] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .ubiquitousItemDownloadingStatusKey]) else { return [] }
        return walker.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    static func files(in folder: URL) -> [URL] {
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        return found.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    static func isCurrent(_ file: URL) -> Bool {
        var file = file
        file.removeAllCachedResourceValues()
        if let status = try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus {
            return status == .current
        }
        return !isDataless(file)
    }

    static func isHere(_ file: URL) -> Bool {
        var file = file
        file.removeAllCachedResourceValues()
        let status = (try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus
        return status != .notDownloaded && !isDataless(file)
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
