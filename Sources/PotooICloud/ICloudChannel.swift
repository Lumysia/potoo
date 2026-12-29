#if canImport(Darwin)
import Foundation
import PotooInterface
import PotooSaveSync

/// Saves through the app's iCloud container, for the devices on one Apple account.
public actor ICloudChannel: SaveChannel {
    static let accountMarker = ".potoo-account"

    public nonisolated let files: any ChannelFiles = ICloudFiles()
    private let container: String?
    private let hub = EventHub<[URL]>()
    private var watch: Task<Void, Never>?
    private var isWatchWanted = false

    public init(container: String?) {
        self.container = container
    }

    public func status() async -> SaveCloudStatus {
        guard FileManager.default.ubiquityIdentityToken != nil else { return .signedOut }
        do {
            return .available(account: try await account())
        } catch {
            return .unavailable(error)
        }
    }

    public func folder() async throws(Reason) -> URL {
        let documents = try await documents()
        watchIfWanted()
        return documents
    }

    public nonisolated func changes() -> AsyncStream<[URL]> {
        let stream = hub.subscribe()
        Task { await self.wantWatch() }
        return stream
    }

    private func wantWatch() async {
        if watch == nil { isWatchWanted = true }
        _ = try? await folder()
    }

    private func watchIfWanted() {
        guard isWatchWanted else { return }
        isWatchWanted = false
        watch = Task { [hub] in
            var known: [URL: Contents] = [:]
            for await files in CloudWatch.changes() {
                let changed = files.filter { file in
                    let contents = Contents(of: file)
                    return known.updateValue(contents, forKey: file) != contents
                }
                if !changed.isEmpty { hub.send(changed) }
            }
        }
    }

    private struct Contents: Equatable {
        var modified: Date?
        var size: Int?
        var status: URLUbiquitousItemDownloadingStatus?

        init(of file: URL) {
            var file = file
            file.removeAllCachedResourceValues()
            let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .ubiquitousItemDownloadingStatusKey])
            modified = values?.contentModificationDate
            size = values?.fileSize
            status = values?.ubiquitousItemDownloadingStatus
        }
    }

    private func documents() async throws(Reason) -> URL {
        guard let documents = await ICloudFiles.documents(in: container) else { throw Reason.cloudUnavailable.with(["step": "container"]) }
        return documents
    }

    private func account() async throws(Reason) -> String {
        let marker = try await documents().appendingPathComponent(Self.accountMarker)
        var account = ""
        try files.change(marker) { url in
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let existing = try? String(contentsOf: url, encoding: .utf8), !existing.isEmpty {
                account = existing.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                account = UUID().uuidString
                try Data(account.utf8).write(to: url, options: .atomic)
            }
        }
        return account
    }
}
#endif
