import Foundation
import PotooInterface

/// A wake-up whenever an entry of a download folder comes, goes or is renamed, or the cable file
/// in it grows. Only Darwin devices are written to over a cable; elsewhere it never wakes.
public enum CableWatch {
    public static func changes(in folder: URL) -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        #if canImport(Darwin)
        let watch = FolderWatch(folder: folder, continuation: continuation)
        continuation.onTermination = { _ in watch.cancel() }
        #endif
        return stream
    }
}

#if canImport(Darwin)
private final class FolderWatch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "io.github.lumysia.potoo.cable-watch")
    private let folder: URL
    private let continuation: AsyncStream<Void>.Continuation
    private var folderSource: (any DispatchSourceFileSystemObject)?
    private var fileSource: (any DispatchSourceFileSystemObject)?

    init(folder: URL, continuation: AsyncStream<Void>.Continuation) {
        self.folder = folder
        self.continuation = continuation
        queue.sync {
            folderSource = source(folder, events: [.write, .rename, .delete])
            followCableFile()
        }
    }

    func cancel() {
        queue.async { [self] in
            folderSource?.cancel()
            fileSource?.cancel()
            folderSource = nil
            fileSource = nil
        }
    }

    private func followCableFile() {
        fileSource?.cancel()
        fileSource = source(folder.appending(path: CableWantList.partName), events: [.extend, .write, .rename, .delete])
    }

    private func source(_ url: URL, events: DispatchSource.FileSystemEvent) -> (any DispatchSourceFileSystemObject)? {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: events, queue: queue)
        let isFolder = url == folder
        source.setEventHandler { [weak self] in
            guard let self else { return }
            if isFolder || !source.data.isDisjoint(with: [.rename, .delete]) { followCableFile() }
            continuation.yield()
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }
}
#endif
