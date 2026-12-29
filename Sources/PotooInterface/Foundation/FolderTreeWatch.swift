import Dispatch
import Foundation

extension PathWatch {
    /// Signals when an entry comes, goes, is renamed or is written to in `folder` or in a folder up
    /// to `depth` below it. Makes `folder` when it isn't there. Each thing watched holds a file
    /// open and an app may hold few, so at most `limit` are: the folders first, the nearest before
    /// the deeper ones, then the files of the folders with the fewest. A write to a file past that
    /// isn't told.
    public static func changes(in folder: URL, depth: Int, limit: Int = 128) -> AsyncStream<Void> {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let tree = FolderTreeWatch(folder, depth: depth, limit: limit) { continuation.yield() }
        continuation.onTermination = { _ in tree.cancel() }
        tree.start()
        return stream
    }
}

private final class FolderTreeWatch: @unchecked Sendable {
    private let folder: URL
    private let depth: Int
    private let limit: Int
    private let changed: @Sendable () -> Void
    private let queue = DispatchQueue(label: AppBundle.identifier + ".folder-tree")
    private var watches: [String: PathWatch] = [:]
    private var isCancelled = false

    init(_ folder: URL, depth: Int, limit: Int, _ changed: @escaping @Sendable () -> Void) {
        self.folder = folder
        self.depth = depth
        self.limit = limit
        self.changed = changed
    }

    func start() {
        queue.sync { watch() }
    }

    func cancel() {
        queue.async {
            self.isCancelled = true
            self.watches = [:]
        }
    }

    private func watch() {
        guard !isCancelled else { return }
        let (folders, files) = entries()
        let wanted = (folders + files).prefix(limit)
        let paths = Set(wanted.map(\.path))
        let folderPaths = Set(folders.map(\.path))
        watches = watches.filter { paths.contains($0.key) }
        for url in wanted where watches[url.path] == nil {
            let path = url.path
            let isFolder = folderPaths.contains(path)
            watches[path] = PathWatch(url, on: queue) { [weak self] change in
                guard let self else { return }
                if change == .gone { watches[path] = nil }
                if isFolder || change == .gone { watch() }
                changed()
            }
        }
    }

    /// The files are there only where the system says nothing of them through their folder:
    /// inotify tells of a write to a folder's file, a Darwin folder only of its entries.
    private func entries() -> (folders: [URL], files: [URL]) {
        var folders = [folder]
        var files: [[URL]] = []
        var level = [folder]
        for step in 0...depth {
            var next: [URL] = []
            for folder in level {
                let children = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
                let inside = Dictionary(grouping: children) { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                next += inside[true] ?? []
                #if canImport(Darwin)
                files.append(inside[false] ?? [])
                #endif
            }
            guard step < depth else { break }
            folders += next
            level = next
        }
        return (folders, files.sorted { $0.count < $1.count }.flatMap { $0 })
    }
}
