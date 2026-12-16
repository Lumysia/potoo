#if canImport(Darwin)
import CoreServices
import Foundation

/// One wake-up for whatever can change what a set of folders holds: a change anywhere below
/// `trees`, or an entry coming or going directly in one of `directories` (a drive among the
/// mounted ones, a settings file replaced in its folder).
public final class FolderSignals: @unchecked Sendable {
    private let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    private let queue = DispatchQueue(label: "io.github.lumysia.potoo.folder-signals")
    private var sources: [any DispatchSourceFileSystemObject] = []
    private var events: FSEventStreamRef?

    public init(trees: [URL] = [], directories: [URL]) {
        (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        for directory in directories {
            let descriptor = open(directory.path, O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename, .revoke], queue: queue)
            source.setEventHandler { [continuation] in continuation.yield() }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            sources.append(source)
        }
        guard !trees.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<FolderSignals>.fromOpaque(info).takeUnretainedValue().continuation.yield()
        }
        let paths = trees.map(\.path) as CFArray
        guard let stream = FSEventStreamCreate(nil, callback, &context, paths, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 5, FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot)) else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        events = stream
    }

    /// Returns at the next change, or when the waiting task is cancelled.
    public func next() async {
        var iterator = changes.makeAsyncIterator()
        _ = await iterator.next()
    }

    public func cancel() {
        queue.sync {
            sources.forEach { $0.cancel() }
            sources = []
            if let events {
                FSEventStreamStop(events)
                FSEventStreamInvalidate(events)
                FSEventStreamRelease(events)
            }
            events = nil
        }
        continuation.finish()
    }
}
#endif
