import Foundation
import PotooInterface

/// Signals when something changes in a folder or below it, whoever changed it.
public enum FolderChanges {
    public static func stream(in folder: URL) -> AsyncStream<Void> {
        #if os(macOS)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return FolderSignals.stream(trees: [folder], latency: 1)
        #else
        return PathWatch.changes(in: folder, depth: 3)
        #endif
    }
}
