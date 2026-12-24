#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import Foundation
import PotooInterface

/// One move of the games, as an empty file that lies in them while they move.
struct MoveMark: Codable, Equatable {
    private let id: UUID

    var name: String { ".potoo-move-\(id.uuidString)" }

    init() {
        id = UUID()
    }

    init(from decoder: any Decoder) throws {
        id = try decoder.singleValueContainer().decode(UUID.self)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(id)
    }

    func staging(for folder: URL) -> URL {
        folder.deletingLastPathComponent().appendingPathComponent(".\(folder.lastPathComponent).\(id.uuidString)", isDirectory: true)
    }

    func put(in folder: URL) throws(Reason) {
        do {
            try Data().write(to: folder.appendingPathComponent(name))
        } catch {
            throw Reason(error)
        }
    }

    func isIn(_ folder: URL) -> Bool {
        GamesFolder.kind(of: folder.appendingPathComponent(name)) == S_IFREG
    }

    func remove(from folder: URL) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
    }
}

enum GamesFolder {
    /// A link counts by itself, wherever it leads; nil with `errno` set for what can't be read.
    static func kind(of url: URL) -> mode_t? {
        var found = stat()
        return lstat(url.path, &found) == 0 ? found.st_mode & S_IFMT : nil
    }

    /// What can't be read counts as being there.
    static func exists(_ url: URL) -> Bool {
        kind(of: url) != nil || (errno != ENOENT && errno != ENOTDIR)
    }

    static func isFree(_ url: URL) throws(Reason) -> Bool {
        guard let kind = kind(of: url) else {
            if errno == ENOENT { return true }
            throw posixFailure()
        }
        guard kind == S_IFDIR else { return false }
        do {
            return try FileManager.default.contentsOfDirectory(atPath: url.path).isEmpty
        } catch {
            throw Reason(error)
        }
    }

    /// Takes away an empty folder and nothing else.
    static func clear(_ url: URL) throws(Reason) {
        guard rmdir(url.path) != 0, errno != ENOENT else { return }
        if errno == ENOTEMPTY || errno == EEXIST || errno == ENOTDIR { throw Reason.gamesFolderTaken.with(["folder": url.path]) }
        throw posixFailure()
    }

    static func rename(_ source: URL, to target: URL) throws(Reason) {
        do {
            try FileManager.default.moveItem(at: source, to: target)
        } catch {
            throw Reason(error)
        }
    }

    static func remove(_ folder: URL, last: String? = nil) throws(Reason) {
        guard exists(folder) else { return }
        let manager = FileManager.default
        do {
            if let last, kind(of: folder) == S_IFDIR {
                for name in try manager.contentsOfDirectory(atPath: folder.path) where name != last {
                    try manager.removeItem(at: folder.appendingPathComponent(name))
                }
            }
            try manager.removeItem(at: folder)
        } catch {
            throw Reason(error)
        }
    }

    static func posixFailure() -> Reason {
        Reason(POSIXError(.init(rawValue: errno) ?? .EIO))
    }
}
