import Foundation
import PotooInterface
import Synchronization

/// Where this device keeps its games: `games-location.json` beside the device's id, absent while
/// they are in the default folder. It is read once when the device opens and kept in memory, so
/// every reader sees a move at once; only a move writes it. A move under way also notes the
/// folder it leaves, and `finish()` completes what the note says, at the move's end or at the
/// next open if the app stopped first.
final class GamesFolderRecord: Sendable {
    struct Stored: Codable, Equatable {
        /// The games folder's path; nil for the default.
        var folder: String?
        /// The folder the games left, still to be renamed into place or deleted.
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

    /// Writes the file first, then the value everyone reads.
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

    /// Completes a move: renames the folder left behind into place when the games never reached
    /// their new folder on the same drive, or deletes it once they are in the new one. When the
    /// new one is gone and can't be reached by a rename, the folder left behind is the games
    /// folder again. Waits while either drive is away; what fails keeps the note and is tried
    /// again at the next open.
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

/// Facts about the volume a path is on.
enum Volume {
    /// Whether two existing paths are on one volume, so one can be renamed into the other.
    static func same(_ one: URL, _ other: URL) -> Bool {
        guard let first = id(of: one), let second = id(of: other) else { return false }
        return first == second
    }

    static func id(of url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.systemNumber] as? NSNumber)?.intValue
    }

    /// The free space a write can use on the volume `url` is on, measured at its nearest
    /// existing folder.
    static func freeBytes(at url: URL) throws(Reason) -> Int64 {
        do {
            let attributes = try FileManager.default.attributesOfFileSystem(forPath: existing(url).path)
            return (attributes[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        } catch {
            throw Reason(error)
        }
    }

    /// The path itself or its nearest parent that exists.
    static func existing(_ url: URL) -> URL {
        var url = url.standardizedFileURL
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 {
            url = url.deletingLastPathComponent()
        }
        return url
    }
}
