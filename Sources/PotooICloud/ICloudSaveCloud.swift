#if canImport(Darwin)
import Foundation
import PotooInterface

/// The save cloud on Apple devices: in the app's iCloud container, one folder per game under
/// `Saves`, where the engine keeps a file per person and one for the device's own save, so two
/// people signed in to one Apple account never share a player's save. The engine's own sync reads
/// and writes the save files; this type only finds the folder, brings its files down, keeps this
/// device's lineage file and reports changes.
public actor ICloudSaveCloud: SaveCloud {
    static let accountMarker = ".potoo-account"
    static let savesFolder = "Saves"

    private let container: String?
    private let device: DeviceID
    private let person: PersonID
    private let hub = EventHub<TitleID>()
    private var watch: CloudWatch?
    private var isWatchWanted = false

    /// `container` is the iCloud container identifier; nil takes the app's first one.
    public init(container: String?, device: DeviceID, person: PersonID) {
        self.container = container
        self.device = device
        self.person = person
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
        try CloudFiles.coordinated(writing: folder) { url in
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return folder
    }

    public func download(_ title: TitleID) async throws(Reason) {
        try await CloudFiles.bringDown(CloudFiles.files(under: try await folder(of: title)))
    }

    public func lineage(of title: TitleID, owner: SaveOwner, as part: SavePart) async throws(Reason) -> SaveLineage {
        SaveLineage(try await history(in: try await folder(of: title)) { LineageFile.entries(in: $0, owner: owner, as: part) })
    }

    public func jointSaves(of title: TitleID) async throws(Reason) -> JointCloudSaves? {
        let folder = try await documents().appendingPathComponent(LineageFile.space(of: person), isDirectory: true).appendingPathComponent(title.rawValue, isDirectory: true)
        let files = CloudFiles.files(under: folder)
        guard !files.isEmpty else { return nil }
        try await CloudFiles.bringDown(files)
        return JointCloudSaves(folder: folder, history: try await history(in: folder, LineageFile.jointEntries))
    }

    private func history(in folder: URL, _ entries: (Data) -> [SaveLineageEntry]) async throws(Reason) -> [SaveLineageEntry] {
        let files = CloudFiles.files(under: folder.appendingPathComponent(LineageFile.folderName, isDirectory: true)).filter { $0.pathExtension == LineageFile.fileExtension }
        try await CloudFiles.bringDown(files)
        var found: [SaveLineageEntry] = []
        for file in files {
            try CloudFiles.coordinated(reading: file) { url in
                found += entries(try Data(contentsOf: url))
            }
        }
        return found
    }

    public func append(_ entry: SaveLineageEntry, owner: SaveOwner) async throws(Reason) {
        let folder = try await folder(of: entry.title).appendingPathComponent(LineageFile.folderName, isDirectory: true)
        let file = folder.appendingPathComponent(LineageFile.name(for: device))
        if FileManager.default.fileExists(atPath: file.path) { try await CloudFiles.bringDown([file]) }
        try CloudFiles.coordinated(writing: file, options: .forMerging) { url in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try LineageFile.append(entry, owner: owner, to: url)
        }
    }

    public nonisolated func changes() -> AsyncStream<TitleID> {
        let stream = hub.subscribe()
        Task { await self.wantWatch() }
        return stream
    }

    private func wantWatch() async {
        if watch == nil { isWatchWanted = true }
        _ = try? await saves()
    }

    /// Starts watching at the first time the saves folder can be reached: the account may sign in
    /// long after someone asked for changes.
    private func watchIfWanted(_ saves: URL) async {
        guard isWatchWanted else { return }
        isWatchWanted = false
        let hub = hub
        watch = await CloudWatch(saves: saves) { title in hub.send(title) }
    }

    private func documents() async throws(Reason) -> URL {
        guard let documents = await CloudFiles.documents(in: container) else { throw Reason.cloudUnavailable.with(["step": "container"]) }
        return documents
    }

    private func saves() async throws(Reason) -> URL {
        let saves = try await documents().appendingPathComponent(Self.savesFolder, isDirectory: true)
        await watchIfWanted(saves)
        return saves
    }

    /// An id every device signed in to the same iCloud account reads alike: a marker file the
    /// first device writes into the container.
    private func account() async throws(Reason) -> String {
        let marker = try await documents().appendingPathComponent(Self.accountMarker)
        var account = ""
        try CloudFiles.coordinated(writing: marker, options: .forMerging) { url in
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

/// Watches the saves folder for changes iCloud brings in and names the game folders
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
