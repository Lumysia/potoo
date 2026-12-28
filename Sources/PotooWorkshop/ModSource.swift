import Foundation
import PotooInterface
import ZIPFoundation

struct ModSource {
    let folder: URL
    private let scratch: URL?

    init(_ source: URL, scratch: URL) throws(Reason) {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isFolder) else {
            throw Reason.notFound.with(["file": source.lastPathComponent])
        }
        if isFolder.boolValue {
            folder = source
            self.scratch = nil
            return
        }
        let work = scratch.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let inside = work.appendingPathComponent(source.deletingPathExtension().lastPathComponent, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
            if Self.isArchive(source) {
                try FileManager.default.unzipItem(at: source, to: inside)
            } else {
                try FileManager.default.copyItem(at: source, to: inside.appendingPathComponent(source.lastPathComponent))
            }
        } catch {
            try? FileManager.default.removeItem(at: work)
            throw Self.isArchive(source) ? Reason.archiveUnreadable : Reason(error)
        }
        folder = inside
        self.scratch = work
    }

    func discard() {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    static func looksLikeArchive(_ file: URL) -> Bool {
        ["zip", "7z", "rar"].contains(file.pathExtension.lowercased()) || isArchive(file)
    }

    static func isArchive(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)) == Data([0x50, 0x4B, 0x03, 0x04])
    }
}
