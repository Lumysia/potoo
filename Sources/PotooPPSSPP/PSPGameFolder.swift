import Foundation
import PotooInterface

/// A game's folder on a memory stick. The game keeps files of its own there, so what Potoo adds are
/// links to single files, and those are all it ever takes away.
struct PSPGameFolder {
    let url: URL

    /// The files of a later folder win, and the game's own win over all.
    func show(_ folders: [URL]) throws(Reason) {
        let manager = FileManager.default
        do {
            for place in Self.files(in: url) where (try? manager.destinationOfSymbolicLink(atPath: url.appendingPathComponent(place).path)) != nil {
                try manager.removeItem(at: url.appendingPathComponent(place))
            }
            var shown: [String: URL] = [:]
            for folder in folders {
                for file in Self.files(in: folder) { shown[file] = folder.appendingPathComponent(file) }
            }
            for (file, target) in shown {
                let place = url.appendingPathComponent(file)
                guard !manager.fileExists(atPath: place.path) else { continue }
                try manager.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
                try manager.createSymbolicLink(atPath: place.path, withDestinationPath: target.path)
            }
        } catch {
            throw Reason(error)
        }
    }

    private static func files(in folder: URL) -> [String] {
        guard let every = FileManager.default.enumerator(atPath: folder.path) else { return [] }
        return every.compactMap { $0 as? String }.filter { path in
            (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(path).path)[.type] as? FileAttributeType) != .typeDirectory
        }
    }
}
