import Foundation
import PotooInterface
import Synchronization

final class GamesFolderRecord: Sendable {
    struct Stored: Codable, Equatable {
        var folder: String?
        var leaving: String?
    }

    static let fileName = "games-location.json"

    let file: URL
    let defaultFolder: URL
    let volumes: URL
    private let stored: Mutex<Stored>

    init(file: URL, defaultFolder: URL, volumes: URL) throws(Reason) {
        self.file = file
        self.defaultFolder = defaultFolder
        self.volumes = volumes
        guard FileManager.default.fileExists(atPath: file.path) else {
            stored = Mutex(Stored())
            return
        }
        do {
            stored = Mutex(try JSONDecoder().decode(Stored.self, from: Data(contentsOf: file)))
        } catch {
            throw Reason.malformed.with(["file": Self.fileName])
        }
    }

    var current: Stored {
        stored.withLock { $0 }
    }

    var folder: URL {
        stored.withLock { $0.folder }.map(Self.url) ?? defaultFolder
    }

    var isDefault: Bool {
        stored.withLock { $0.folder == nil }
    }

    var leaving: URL? {
        stored.withLock { $0.leaving }.map(Self.url)
    }

    func write(_ new: Stored) throws(Reason) {
        do {
            if new == Stored() {
                if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            } else {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                try encoder.encode(new).write(to: file, options: .atomic)
            }
        } catch {
            throw Reason(error)
        }
        stored.withLock { $0 = new }
    }

    /// Waits while either drive is away; what fails keeps the note and is tried again at the next
    /// open.
    func finish() throws(Reason) {
        guard let leaving else { return }
        let folder = folder
        guard FolderPresence.of(folder, volumes: volumes) != .disconnected, FolderPresence.of(leaving, volumes: volumes) != .disconnected else { return }
        let manager = FileManager.default
        do {
            if manager.fileExists(atPath: leaving.path) {
                let parent = folder.deletingLastPathComponent()
                if manager.fileExists(atPath: folder.path) {
                    try manager.removeItem(at: leaving)
                } else if Volume.same(leaving, Volume.existing(parent)) {
                    try manager.createDirectory(at: parent, withIntermediateDirectories: true)
                    try manager.moveItem(at: leaving, to: folder)
                } else {
                    let isDefault = GameFolderList.normalized(leaving.path) == GameFolderList.normalized(defaultFolder.path)
                    return try write(Stored(folder: isDefault ? nil : leaving.path))
                }
            }
            try write(Stored(folder: current.folder))
        } catch {
            throw Reason(error)
        }
    }

    private static func url(_ path: String) -> URL {
        URL(fileURLWithPath: path, isDirectory: true)
    }
}

enum Volume {
    static func same(_ one: URL, _ other: URL) -> Bool {
        guard let first = id(of: one), let second = id(of: other) else { return false }
        return first == second
    }

    static func id(of url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.systemNumber] as? NSNumber)?.intValue
    }

    static func freeBytes(at url: URL) throws(Reason) -> Int64 {
        do {
            let attributes = try FileManager.default.attributesOfFileSystem(forPath: existing(url).path)
            return (attributes[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        } catch {
            throw Reason(error)
        }
    }

    static func existing(_ url: URL) -> URL {
        var url = url.standardizedFileURL
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 {
            url = url.deletingLastPathComponent()
        }
        return url
    }
}
