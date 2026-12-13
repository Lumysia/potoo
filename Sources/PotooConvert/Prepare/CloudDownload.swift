#if canImport(Darwin)
import Foundation

public struct CloudDownload: Sendable {
    public var timeout: Duration = .seconds(600)

    public init(timeout: Duration = .seconds(600)) {
        self.timeout = timeout
    }

    public static func notDownloaded(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .ubiquitousItemDownloadingStatusKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return [] }
        var found: [URL] = []
        for case let url as URL in walker {
            let name = url.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(CloudFolders.placeholderExtension), name.count > 1 + CloudFolders.placeholderExtension.count {
                found.append(url.deletingLastPathComponent().appendingPathComponent(String(name.dropFirst().dropLast(CloudFolders.placeholderExtension.count))))
            } else if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true, !isLocal(url) {
                found.append(url)
            }
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0.standardizedFileURL.path).inserted }.sorted { $0.path < $1.path }
    }

    public func download(_ items: [URL], report: (String) -> Void) async -> [URL] {
        var pending: [URL] = []
        for item in items {
            do {
                try FileManager.default.startDownloadingUbiquitousItem(at: item)
                pending.append(item)
            } catch {
                report("cannot start \(item.path): \(error.localizedDescription)")
            }
        }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        var failed = items.filter { !pending.contains($0) }
        while !pending.isEmpty {
            pending.removeAll { item in
                if Self.isLocal(item) {
                    report("downloaded \(item.path)")
                    return true
                }
                if let error = Self.downloadError(item) {
                    report("failed \(item.path): \(error)")
                    failed.append(item)
                    return true
                }
                return false
            }
            guard !pending.isEmpty else { break }
            if clock.now >= deadline {
                for item in pending { report("still not downloaded after \(timeout): \(item.path)") }
                failed += pending
                break
            }
            try? await Task.sleep(for: .seconds(1))
        }
        return failed
    }

    static func isLocal(_ url: URL) -> Bool {
        var url = url
        url.removeAllCachedResourceValues()
        guard Files.isRegular(url), !Files.isEvicted(url) else { return false }
        guard let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus else { return true }
        return status == .current || status == .downloaded
    }

    private static func downloadError(_ url: URL) -> String? {
        var url = url
        url.removeAllCachedResourceValues()
        return (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingErrorKey]))?.ubiquitousItemDownloadingError?.localizedDescription
    }
}
#endif
