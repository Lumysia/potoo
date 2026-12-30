import Foundation
import PotooInterface

/// Saves in the folders the engine itself keeps them in, which is how `SaveFinder` knows them.
enum SaveLayout {
    static func write(_ copies: SaveCopies, device: String, in folder: URL) throws(Reason) {
        let base = SaveCopy.save(in: folder).appendingPathComponent(copies.title.rawValue, isDirectory: true)
        for (kind, copy) in copies.folders {
            try place(copy, to: kind == .device ? URL(fileURLWithPath: base.path + SaveFinder.deviceSuffix, isDirectory: true) : base)
        }
        try UsersRegistry.write([.primary: copies.player], save: base)
        try DeviceUID.store(copies.consoleUser ?? copies.person.map(DeviceUID.derived) ?? device, in: folder)
    }

    private static func place(_ copy: URL, to target: URL) throws(Reason) {
        let manager = FileManager.default
        let source = SaveCopy.save(in: copy)
        do {
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            for suffix in SaveCopy.pieces where manager.fileExists(atPath: SaveCopy.piece(suffix, of: source).path) {
                try manager.copyItem(at: SaveCopy.piece(suffix, of: source), to: SaveCopy.piece(suffix, of: target))
            }
        } catch {
            throw Reason(error)
        }
    }
}
