#if canImport(Darwin)
import Foundation
import PotooInterface

public actor ICloudSaveCloud: SaveCloud {
    static let accountMarker = ".potoo-account"
    static let savesFolder = "Saves"

    private let container: String?
    private let person: PersonRef
    private let hub = EventHub<TitleID>()
    private var watch: Task<Void, Never>?
    private var isWatchWanted = false

    public init(container: String?, person: PersonRef) {
        self.container = container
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

    public func place(of title: TitleID, people: [UserSlot: PersonRef], device owner: PersonRef?) async throws(Reason) -> SaveCloudPlace {
        let folder = try await folder(of: title)
        guard let owner else { return SaveCloudPlace(folder: folder, people: people, device: nil) }
        let device = folder.appendingPathComponent(LineageFile.space(of: owner), isDirectory: true).appendingPathComponent(title.rawValue, isDirectory: true)
        try create(device)
        return SaveCloudPlace(folder: folder, people: people, device: SaveCloudPlace.Device(owner: owner, folder: device))
    }

    private func folder(of title: TitleID) async throws(Reason) -> URL {
        let folder = try await saves().appendingPathComponent(title.rawValue, isDirectory: true)
        try create(folder)
        return folder
    }

    private func create(_ folder: URL) throws(Reason) {
        try CloudFiles.coordinated(writing: folder) { url in
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    public func download(_ title: TitleID, at place: SaveCloudPlace) async throws(Reason) {
        let lineage = place.folder.appendingPathComponent(LineageFile.folderName, isDirectory: true)
        var files: [URL] = []
        for folder in [place.folder, lineage, place.device?.folder].compactMap({ $0 }) { files += try FolderListing.files(in: folder) }
        try await CloudFiles.bringDown(files)
    }

    public func unownedDeviceSave(of title: TitleID) async throws(Reason) -> UnownedCloudSave? {
        let folder = try await folder(of: title)
        let history = try await history(in: folder, LineageFile.unownedDeviceEntries).entries
        guard !history.isEmpty else { return nil }
        try await CloudFiles.bringDown(FolderListing.files(in: folder))
        return UnownedCloudSave(folder: folder, history: history)
    }

    public func lineage(of title: TitleID, owner: SaveOwner, as part: SavePart) async throws(Reason) -> SaveLineage {
        try await history(in: try await folder(of: title)) { LineageFile.entries(in: $0, owner: owner, as: part) }
    }

    public func jointSaves(of title: TitleID) async throws(Reason) -> JointCloudSaves? {
        let folder = try await documents().appendingPathComponent(LineageFile.space(of: person), isDirectory: true).appendingPathComponent(title.rawValue, isDirectory: true)
        let files = try FolderListing.files(under: folder)
        guard !files.isEmpty else { return nil }
        try await CloudFiles.bringDown(files)
        return JointCloudSaves(folder: folder, history: try await history(in: folder, LineageFile.jointEntries).entries)
    }

    private func history(in folder: URL, _ entries: (Data) -> [SaveLineageEntry]) async throws(Reason) -> SaveLineage {
        let files = try FolderListing.files(under: folder.appendingPathComponent(LineageFile.folderName, isDirectory: true)).filter { $0.pathExtension == LineageFile.fileExtension }
        try await CloudFiles.bringDown(files)
        var found = SaveLineage([])
        for file in files {
            try CloudFiles.coordinated(reading: file) { url in
                let data = try Data(contentsOf: url)
                found.entries += entries(data)
                if !LineageFile.isWhole(data) { found.damaged.insert(DeviceRef(file.deletingPathExtension().lastPathComponent)) }
            }
        }
        return found
    }

    public func append(_ entry: SaveLineageEntry, owner: SaveOwner, by device: DeviceRef) async throws(Reason) {
        try await CloudHistory().append(entry, owner: owner, by: device, in: try await folder(of: entry.title))
    }

    public func mend(_ title: TitleID, by device: DeviceRef) async throws(Reason) {
        try await CloudHistory().mend(in: try await folder(of: title), by: device)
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

    private func watchIfWanted(_ saves: URL) async {
        guard isWatchWanted else { return }
        isWatchWanted = false
        let root = saves.standardizedFileURL.pathComponents
        watch = Task { [hub] in
            var known: [URL: Contents] = [:]
            for await files in CloudWatch.changes() {
                let changed = files.filter { file in
                    let contents = Contents(of: file)
                    return known.updateValue(contents, forKey: file) != contents
                }
                Self.titles(of: changed, under: root).forEach(hub.send)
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

    private static func titles(of files: [URL], under root: [String]) -> Set<TitleID> {
        let folders = files.compactMap { file -> String? in
            let parts = file.standardizedFileURL.pathComponents
            return parts.count > root.count && parts.starts(with: root) ? parts[root.count] : nil
        }
        return Set(folders.filter { !$0.hasPrefix(".") }.map { TitleID($0) })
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
#endif
