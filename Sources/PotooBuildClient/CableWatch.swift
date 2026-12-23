import Foundation
import PotooInterface
import Synchronization

/// A wake-up whenever an entry of a download folder comes, goes or is renamed, or the cable file
/// in it grows.
public enum CableWatch {
    public static func changes(in folder: URL) -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let watch = FolderWatch(folder) { continuation.yield() }
        continuation.onTermination = { _ in watch.cancel() }
        return stream
    }
}

private final class FolderWatch: Sendable {
    private struct Watched {
        var folder: PathWatch?
        var file: PathWatch?
        var isCancelled = false
    }

    private let queue = DispatchQueue(label: "io.github.lumysia.potoo.cable-watch")
    private let folder: URL
    private let wake: @Sendable () -> Void
    private let watched = Mutex(Watched())

    init(_ folder: URL, wake: @escaping @Sendable () -> Void) {
        self.folder = folder
        self.wake = wake
        let watch = PathWatch(folder, on: queue) { [weak self] _ in
            self?.followCableFile()
            wake()
        }
        watched.withLock { $0.folder = watch }
        followCableFile()
    }

    func cancel() {
        watched.withLock { $0 = Watched(isCancelled: true) }
    }

    private func followCableFile() {
        let file = PathWatch(folder.appending(path: CableWantList.partName), on: queue) { [weak self] change in
            if change == .gone { self?.followCableFile() }
            self?.wake()
        }
        watched.withLock { if !$0.isCancelled { $0.file = file } }
    }
}
