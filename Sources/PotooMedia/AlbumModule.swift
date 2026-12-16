import Foundation
import PotooInterface

/// The albums as folders: `root/<title>/` holds a game's screenshots and recordings as the
/// engine wrote them. Listing reads the folders, so a file the player adds or removes by hand
/// counts too.
public actor AlbumModule: Media {
    static let kinds: [String: MediaItem.Kind] = ["png": .screenshot, "jpg": .screenshot, "jpeg": .screenshot, "heic": .screenshot, "mp4": .recording, "mov": .recording]

    private let root: URL
    private let hub = EventHub<TitleID>()
    private var watched: [TitleID: FolderWatch] = [:]

    public init(root: URL) {
        self.root = root
    }

    public func folder(of title: TitleID) throws(Reason) -> URL {
        let folder = root.appendingPathComponent(title.rawValue, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw Reason.unexpected.with(["folder": "album"])
        }
        watch(folder, of: title)
        return folder
    }

    public func items(of title: TitleID?) -> [MediaItem] {
        let titles = title.map { [$0] } ?? titlesOnDisk()
        return titles.flatMap(items(in:)).sorted { ($0.captured, $0.id.rawValue) > ($1.captured, $1.id.rawValue) }
    }

    public func remove(_ id: MediaID) throws(Reason) {
        guard let item = items(of: nil).first(where: { $0.id == id }) else { throw .notFound }
        do {
            try FileManager.default.removeItem(at: item.location)
        } catch {
            throw Reason.unexpected.with(["folder": "album"])
        }
        hub.send(item.title)
    }

    public nonisolated func changes() -> AsyncStream<TitleID> {
        hub.subscribe()
    }

    private func titlesOnDisk() -> [TitleID] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        return folders.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.map { TitleID($0.lastPathComponent) }
    }

    private func items(in title: TitleID) -> [MediaItem] {
        let folder = root.appendingPathComponent(title.rawValue, isDirectory: true)
        watch(folder, of: title)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)) ?? []
        return files.compactMap { file in
            guard let kind = Self.kinds[file.pathExtension.lowercased()] else { return nil }
            let captured = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return MediaItem(id: MediaID("\(title.rawValue)/\(file.lastPathComponent)"), kind: kind, title: title, captured: captured, location: file)
        }
    }

    private func watch(_ folder: URL, of title: TitleID) {
        guard watched[title] == nil else { return }
        let hub = hub
        watched[title] = FolderWatch(folder) { hub.send(title) }
    }
}
