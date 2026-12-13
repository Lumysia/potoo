import Foundation
import PotooInterface

enum SaveCopy {
    static let parts = ["", "_device", ".size", "_device.size"]

    static func clone(_ snapshot: URL, into folder: URL) throws(Reason) {
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in try manager.contentsOfDirectory(atPath: snapshot.path) where !name.hasPrefix(".") {
                try manager.copyItem(at: snapshot.appendingPathComponent(name), to: folder.appendingPathComponent(name))
            }
        } catch {
            throw Reason(error)
        }
    }
}
