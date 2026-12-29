import PotooSaveSync
#if canImport(Darwin)
import Foundation
import PotooInterface
import Synchronization

/// Files in iCloud, or in a folder of another app that keeps some of them elsewhere, as iCloud Drive and most storage apps do.
public struct ICloudFiles: ChannelFiles {
    private static let patience: Duration = .seconds(60)

    public init() {}

    static func documents(in container: String?) async -> URL? {
        guard FileManager.default.ubiquityIdentityToken != nil else { return nil }
        let root = await Task.detached { FileManager.default.url(forUbiquityContainerIdentifier: container) }.value
        return root?.appendingPathComponent("Documents", isDirectory: true)
    }

    public func bringDown(_ files: [URL]) async throws(Reason) {
        let waiting = files.filter { !isCurrent($0) }
        guard !waiting.isEmpty else { return }
        for file in waiting { startDownload(of: file) }
        guard try await downloaded(waiting, patience: Self.patience, when: isCurrent) else {
            throw Reason.cloudUnavailable.with(["step": "download", "why": "timeout"])
        }
        for file in files { try coordinated(reading: file) { _ in } }
    }

    func bringHere(_ files: [URL], patience: Duration) async -> Bool {
        for file in files where !isCurrent(file) { startDownload(of: file) }
        return (try? await downloaded(files.filter { !isHere($0) }, patience: patience, when: isHere)) ?? false
    }

    /// Only what iCloud keeps can be asked for this way. A coordinated read brings the rest.
    private func startDownload(of file: URL) {
        try? FileManager.default.startDownloadingUbiquitousItem(at: file)
    }

    private func downloaded(_ files: [URL], patience: Duration, when isReady: (URL) -> Bool) async throws(Reason) -> Bool {
        guard !files.isEmpty else { return true }
        let refusal = Refusal()
        do {
            return try await Arrival.wait(for: arrivals(of: files, refusal), patience: patience) {
                let waiting = files.filter { !isReady($0) }
                if !waiting.isEmpty, let failed = refusal.error ?? waiting.compactMap({ downloadError(of: $0) }).first {
                    throw Reason.cloudUnavailable.with(["step": "download", "code": String(failed.code)])
                }
                return waiting.isEmpty
            }
        } catch {
            throw Reason(error)
        }
    }

    /// Why the files can't be read, once the system said so.
    private final class Refusal: Sendable {
        private let code = Mutex<(domain: String, code: Int)?>(nil)

        var error: NSError? { code.withLock { $0 }.map { NSError(domain: $0.domain, code: $0.code) } }

        func note(_ error: any Error) {
            let error = error as NSError
            code.withLock { $0 = (error.domain, error.code) }
        }
    }

    private func arrivals(of files: [URL], _ refusal: Refusal) -> AsyncStream<Void> {
        AsyncStream { continuation in
            let watch = Task {
                for await _ in CloudWatch.changes() { continuation.yield() }
            }
            nonisolated(unsafe) let coordinator = NSFileCoordinator()
            coordinator.coordinate(with: files.map { .readingIntent(with: $0) }, queue: OperationQueue()) { error in
                if let error { refusal.note(error) }
                continuation.yield()
            }
            continuation.onTermination = { _ in
                watch.cancel()
                coordinator.cancel()
            }
        }
    }

    func isCurrent(_ file: URL) -> Bool {
        var file = file
        file.removeAllCachedResourceValues()
        if let status = try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus {
            return status == .current
        }
        return !isDataless(file)
    }

    func isHere(_ file: URL) -> Bool {
        var file = file
        file.removeAllCachedResourceValues()
        let status = (try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus
        return status != .notDownloaded && !isDataless(file)
    }

    func isDataless(_ file: URL) -> Bool {
        var info = stat()
        guard lstat(file.path, &info) == 0 else { return false }
        return info.st_flags & UInt32(SF_DATALESS) != 0
    }

    func downloadError(of file: URL) -> NSError? {
        var file = file
        file.removeAllCachedResourceValues()
        return (try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingErrorKey]).ubiquitousItemDownloadingError) as NSError?
    }

    public func read(_ file: URL) throws(Reason) -> Data {
        var data = Data()
        try coordinated(reading: file) { url in data = try Data(contentsOf: url) }
        return data
    }

    public func create(_ folder: URL) throws(Reason) {
        try coordinated(writing: folder) { url in try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    }

    public func change(_ file: URL, _ body: (URL) throws -> Void) throws(Reason) {
        try coordinated(writing: file, options: .forMerging, body)
    }

    private func coordinated(reading url: URL, _ body: (URL) throws -> Void) throws(Reason) {
        var failure: NSError?
        var thrown: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { url in
            do { try body(url) } catch { thrown = error }
        }
        if let failure { throw Reason.cloudUnavailable.with(["step": "read", "code": String(failure.code)]) }
        if let thrown { throw Reason(thrown) }
    }

    private func coordinated(writing url: URL, options: NSFileCoordinator.WritingOptions = [], _ body: (URL) throws -> Void) throws(Reason) {
        var failure: NSError?
        var thrown: (any Error)?
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &failure) { url in
            do { try body(url) } catch { thrown = error }
        }
        if let failure { throw Reason.cloudUnavailable.with(["step": "write", "code": String(failure.code)]) }
        if let thrown { throw Reason(thrown) }
    }
}
#else
/// Only Apple's systems have iCloud; elsewhere its folder is an ordinary one.
public typealias ICloudFiles = PlainFiles
#endif
