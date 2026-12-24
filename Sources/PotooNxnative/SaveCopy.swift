import Foundation
import PotooInterface

enum SaveCopy {
    static let name = "save"
    static let deviceName = "save_device"
    static let pieces = ["", ".size"]

    static func save(in folder: URL) -> URL {
        folder.appendingPathComponent(name, isDirectory: true)
    }

    static func piece(_ suffix: String, of save: URL) -> URL {
        URL(fileURLWithPath: save.path + suffix, isDirectory: suffix.isEmpty)
    }

    static func clone(_ copy: URL, name: String = name, into folder: URL) throws(Reason) {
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

    static func holdsFiles(_ folder: URL) throws(Reason) -> Bool {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0 != ".DS_Store" }
        } catch CocoaError.fileReadNoSuchFile {
            return false
        } catch {
            throw Reason(error)
        }
    }
}
