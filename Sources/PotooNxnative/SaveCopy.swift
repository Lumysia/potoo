import Foundation
import PotooInterface

package enum SaveCopy {
    package static let name = "save"
    package static let deviceName = "save_device"
    package static let pieces = ["", ".size"]
    /// With what the engine keeps beside a save in place.
    static let allPieces = pieces + [".sync", ".pending", ".pull", "-backups"]

    package static func save(in folder: URL) -> URL {
        folder.appendingPathComponent(name, isDirectory: true)
    }

    package static func piece(_ suffix: String, of save: URL) -> URL {
        URL(fileURLWithPath: save.path + suffix, isDirectory: suffix.isEmpty)
    }

    package static func clone(_ copy: URL, name: String = name, into folder: URL) throws(Reason) {
        let manager = FileManager.default
        let source = copy.appendingPathComponent(name, isDirectory: true), target = save(in: folder)
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            for suffix in pieces where manager.fileExists(atPath: piece(suffix, of: source).path) {
                try manager.copyItem(at: piece(suffix, of: source), to: piece(suffix, of: target))
            }
        } catch {
            throw Reason(error)
        }
    }

    package static func holdsFiles(_ folder: URL) throws(Reason) -> Bool {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0 != ".DS_Store" }
        } catch CocoaError.fileReadNoSuchFile {
            return false
        } catch {
            throw Reason(error)
        }
    }
}
