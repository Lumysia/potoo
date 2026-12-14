#if canImport(Darwin)
import Foundation
import PotooInterface

/// One person's save cloud on Apple devices: in the app's iCloud container, a folder of their
/// own under Documents, so two people signed in to one Apple account never share a save, and
/// one folder per game inside it. The engine's own sync reads and writes the save files; this
/// type only finds the folder, brings its files down, keeps this device's lineage file and
/// reports changes.
public actor ICloudSaveCloud: SaveCloud {
    static let accountMarker = ".potoo-account"

    private let container: String?
    private let device: DeviceID
    private let space: String
    private let hub = EventHub<TitleID>()
    private var watch: CloudWatch?

    /// `container` is the iCloud container identifier; nil takes the app's first one.
    public init(container: String?, device: DeviceID, person: PersonID) {
        self.container = container
        self.device = device
        space = Self.space(of: person)
    }

    /// The folder name of a person's saves: a digest of their id, the same on every device.
    static func space(of person: PersonID) -> String {
        let digest = Digest.sha256(of: Data("potoo-saves:\(person.rawValue)".utf8)).rawValue
        return "p_" + digest.drop { $0 != ":" }.dropFirst().prefix(16)
    }

    public func status() async -> SaveCloudStatus {
        guard FileManager.default.ubiquityIdentityToken != nil else { return .signedOut }
        do {
            return .available(account: try await account())
        } catch {
            return .unavailable(error)
        }
    }

    public func folder(of title: TitleID) async throws(Reason) -> URL {
        let folder = try await saves().appendingPathComponent(title.rawValue, isDirectory: true)
        try Self.coordinated(writing: folder) { url in
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return folder
    }

    public func download(_ title: TitleID) async throws(Reason) {
        let folder = try await folder(of: title)
        let files = Self.files(under: folder)
        for file in files where !Self.isCurrent(file) {
            do {
                try FileManager.default.startDownloadingUbiquitousItem(at: file)
            } catch {
                throw Reason.cloudUnavailable.with(["step": "download"])
            }
        }
        for file in files where !Self.isCurrent(file) {
            try Self.coordinated(reading: file) { _ in }
        }
    }

    public func lineage(of title: TitleID, slot: UserSlot) async throws(Reason) -> SaveLineage {
        let folder = try await folder(of: title).appendingPathComponent(LineageFile.folderName, isDirectory: true)
        let files = Self.files(under: folder).filter { $0.pathExtension == LineageFile.fileExtension }
        var entries: [SaveLineageEntry] = []
        for file in files {
            try Self.coordinated(reading: file) { url in
                entries += LineageFile.entries(in: (try? Data(contentsOf: url)) ?? Data()).filter { $0.slot == slot }
            }
        }
        return SaveLineage(entries)
    }

    public func append(_ entry: SaveLineageEntry) async throws(Reason) {
        let folder = try await folder(of: entry.title).appendingPathComponent(LineageFile.folderName, isDirectory: true)
        let file = folder.appendingPathComponent(LineageFile.name(for: device))
        let line = try LineageFile.line(entry)
        let header = try LineageFile.header()
        try Self.coordinated(writing: file, options: .forMerging) { url in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) {
                try header.write(to: url, options: .atomic)
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        }
    }

    public nonisolated func changes() -> AsyncStream<TitleID> {
        let stream = hub.subscribe()
        Task { await self.startWatching() }
        return stream
    }

    private func startWatching() async {
        guard watch == nil, let saves = try? await saves() else { return }
        let hub = hub
        watch = await CloudWatch(saves: saves) { title in hub.send(title) }
    }

    private func documents() async throws(Reason) -> URL {
        let container = container
        let root = await Task.detached { FileManager.default.url(forUbiquityContainerIdentifier: container) }.value
        guard let root else { throw Reason.cloudUnavailable.with(["step": "container"]) }
        return root.appendingPathComponent("Documents", isDirectory: true)
    }

    private func saves() async throws(Reason) -> URL {
        try await documents().appendingPathComponent(space, isDirectory: true)
    }

    /// An id every device signed in to the same iCloud account reads alike: a marker file the
    /// first device writes into the container.
    private func account() async throws(Reason) -> String {
        let marker = try await documents().appendingPathComponent(Self.accountMarker)
        var account = ""
        try Self.coordinated(writing: marker, options: .forMerging) { url in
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

    private static func files(under folder: URL) -> [URL] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .ubiquitousItemDownloadingStatusKey]) else { return [] }
        return walker.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    private static func isCurrent(_ file: URL) -> Bool {
        let status = try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
        return status == nil || status == .current
    }

    private static func coordinated(reading url: URL, _ body: (URL) throws -> Void) throws(Reason) {
        var failure: NSError?
        var thrown: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { url in
            do { try body(url) } catch { thrown = error }
        }
        if let failure { throw Reason.cloudUnavailable.with(["step": "read", "code": String(failure.code)]) }
        if let thrown { throw Reason(thrown) }
    }

    private static func coordinated(writing url: URL, options: NSFileCoordinator.WritingOptions = [], _ body: (URL) throws -> Void) throws(Reason) {
        var failure: NSError?
        var thrown: (any Error)?
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &failure) { url in
            do { try body(url) } catch { thrown = error }
        }
        if let failure { throw Reason.cloudUnavailable.with(["step": "write", "code": String(failure.code)]) }
        if let thrown { throw Reason(thrown) }
    }
}

/// Watches a person's saves folder for changes iCloud brings in and names the game folders
/// they touched. NSMetadataQuery needs the main run loop.
@MainActor
final class CloudWatch {
    private let query = NSMetadataQuery()
    private var observers: [NSObjectProtocol] = []

    init(saves: URL, changed: @escaping @Sendable (TitleID) -> Void) {
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(value: true)
        let root = saves.standardizedFileURL.pathComponents
        let report: @Sendable (Notification) -> Void = { note in
            let keys = [NSMetadataQueryUpdateAddedItemsKey, NSMetadataQueryUpdateChangedItemsKey, NSMetadataQueryUpdateRemovedItemsKey]
            let items = keys.flatMap { (note.userInfo?[$0] as? [NSMetadataItem]) ?? [] }
            var titles: Set<String> = []
            for item in items {
                guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
                let parts = url.standardizedFileURL.pathComponents
                guard parts.count > root.count, Array(parts.prefix(root.count)) == root else { continue }
                titles.insert(parts[root.count])
            }
            titles.filter { !$0.hasPrefix(".") }.forEach { changed(TitleID($0)) }
        }
        observers.append(NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidUpdate, object: query, queue: .main, using: report))
        query.start()
    }
}
#endif
