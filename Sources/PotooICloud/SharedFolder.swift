import Foundation
import PotooInterface

enum SharedFolder {
    private static let log = Log("shared-files")

    /// Moves what only this device had into the shared folder and drops the rest: where both
    /// have a file, the shared one is what every other device already uses. The local folder goes
    /// only once everything in it is accounted for; what couldn't move stays for the next time.
    static func moveIn(_ local: URL, to shared: URL, move: (URL, URL) throws -> Void) {
        let manager = FileManager.default
        guard manager.fileExists(atPath: local.path) else { return }
        var left = 0
        let walker = manager.enumerator(at: local, includingPropertiesForKeys: [.isRegularFileKey]) { _, _ in
            left += 1
            return true
        }
        guard let walker else { return }
        let root = local.standardizedFileURL.pathComponents.count
        for case let file as URL in walker {
            do {
                guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
                let target = file.standardizedFileURL.pathComponents.dropFirst(root).reduce(shared) { $0.appendingPathComponent($1) }
                guard !manager.fileExists(atPath: target.path) else { continue }
                try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try move(file, target)
            } catch {
                left += 1
            }
        }
        guard left == 0 else {
            log.problem("move-in left=\(left)")
            return
        }
        try? manager.removeItem(at: local)
    }
}
