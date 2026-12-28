import Dispatch
import Foundation

extension PathWatch {
    /// Signals when an entry comes, goes or is renamed in `folder` or in a folder up to `depth`
    /// below it. Makes `folder` when it isn't there. Each watched folder holds a file open, which
    /// is what `depth` limits.
    public static func changes(in folder: URL, depth: Int) -> AsyncStream<Void> {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let tree = FolderTreeWatch(folder, depth: depth) { continuation.yield() }
        continuation.onTermination = { _ in tree.cancel() }
        tree.start()
        return stream
    }
}

private final class FolderTreeWatch: @unchecked Sendable {
    private let folder: URL
    private let depth: Int
    private let changed: @Sendable () -> Void
    private let queue = DispatchQueue(label: "io.github.lumysia.potoo.folder-tree")
    private var watches: [String: PathWatch] = [:]
    private var isCancelled = false

    init(_ folder: URL, depth: Int, _ changed: @escaping @Sendable () -> Void) {
        self.folder = folder
        self.depth = depth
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
        let folders = [folder] + Self.folders(in: folder, depth: depth)
        let paths = Set(folders.map(\.path))
        watches = watches.filter { paths.contains($0.key) }
        for folder in folders where watches[folder.path] == nil {
            let path = folder.path
            watches[path] = PathWatch(folder, on: queue) { [weak self] change in
                guard let self else { return }
                if change == .gone { watches[path] = nil }
                watch()
                changed()
            }
        }
    }

    private static func folders(in folder: URL, depth: Int) -> [URL] {
        guard depth > 0 else { return [] }
        let children = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return children.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.flatMap { [$0] + folders(in: $0, depth: depth - 1) }
    }
}
