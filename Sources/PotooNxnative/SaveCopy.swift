import Foundation
import PotooInterface

enum SaveCopy {
    static let parts = ["", "_device", ".size", "_device.size"]

    static func clone(_ snapshot: URL, into folder: URL) throws(Reason) {
        let manager = FileManager.default
        let target = folder.appendingPathComponent("save", isDirectory: true)
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            for part in parts {
                let source = URL(fileURLWithPath: snapshot.path + part)
                guard manager.fileExists(atPath: source.path) else { continue }
                try manager.copyItem(at: source, to: URL(fileURLWithPath: target.path + part))
            }
        } catch {
            throw Reason(error)
        }
    }
}
