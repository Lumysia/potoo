#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import Foundation
import PotooInterface
import Synchronization

final class GamesFolderRecord: Sendable {
    struct Stored: Codable, Equatable {
        var folder: String?
        var leaving: String?
        var staging: String?
        var mark: MoveMark?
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
        let stored = current
        if let staging = stored.staging.map(Self.url) {
            guard isConnected(staging) else { return }
            try GamesFolder.remove(staging)
            stored.mark?.remove(from: folder)
            try write(Stored(folder: stored.folder))
        } else if let leaving = stored.leaving.map(Self.url) {
            guard isConnected(folder), isConnected(leaving) else { return }
            try settle(leaving, mark: stored.mark)
        }
    }

    /// What can't be cleared now stays in the note for the next open.
    func giveUp(_ mark: MoveMark, in source: URL, returningTo before: Stored) {
        do throws(Reason) {
            if let staging = current.staging.map(Self.url) {
                guard isConnected(staging) else { return }
                try GamesFolder.remove(staging)
            }
            try write(before)
            mark.remove(from: source)
        } catch {
            stored.withLock { $0 = before }
            Log("storage").problem("phase=give-up-move reason=\(error.logged)")
        }
    }

    /// The mark went into the games before the move and travels with them, so a folder holding it
    /// is the games. Only a marked folder whose marked copy is in use is ever deleted.
    private func settle(_ leaving: URL, mark: MoveMark?) throws(Reason) {
        let folder = folder
        let holdsOriginal = mark?.isIn(leaving) ?? false
        if let mark, mark.isIn(folder) {
            if holdsOriginal { try GamesFolder.remove(leaving, last: mark.name) }
            mark.remove(from: folder)
        } else if GamesFolder.exists(leaving) {
            if GamesFolder.exists(folder) {
                let isEmpty = try GamesFolder.isFree(folder)
                guard holdsOriginal || isEmpty else { return try write(Stored(folder: current.folder)) }
                return try stay(in: leaving, mark: mark)
            }
            let parent = folder.deletingLastPathComponent()
            guard Volume.same(leaving, Volume.existing(parent)) else { return try stay(in: leaving, mark: mark) }
            do {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            } catch {
                throw Reason(error)
            }
            try GamesFolder.rename(leaving, to: folder)
            mark?.remove(from: folder)
        }
        try write(Stored(folder: current.folder))
    }

    private func stay(in leaving: URL, mark: MoveMark?) throws(Reason) {
        mark?.remove(from: leaving)
        let isDefault = GameFolderList.normalized(leaving.path) == GameFolderList.normalized(defaultFolder.path)
        try write(Stored(folder: isDefault ? nil : leaving.path))
    }

    private func isConnected(_ folder: URL) -> Bool {
        FolderPresence.of(folder, volumes: volumes) != .disconnected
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

    /// Returns once what was written to the volume is on the drive.
    static func flush(_ url: URL) throws(Reason) {
        #if canImport(Darwin)
        guard sync_volume_np(url.path, SYNC_VOLUME_FULLSYNC | SYNC_VOLUME_WAIT) == 0 || errno == ENOTSUP else { throw GamesFolder.posixFailure() }
        #else
        sync()
        #endif
    }

    static func existing(_ url: URL) -> URL {
        var url = url.standardizedFileURL
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 {
            url = url.deletingLastPathComponent()
        }
        return url
    }
}
