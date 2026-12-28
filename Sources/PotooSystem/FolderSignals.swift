#if os(macOS)
import CoreServices
import Foundation
import PotooInterface

public final class FolderSignals: @unchecked Sendable {
    private let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    private let queue = DispatchQueue(label: "io.github.lumysia.potoo.folder-signals")
    private var watches: [PathWatch] = []
    private var events: FSEventStreamRef?

    public init(trees: [URL] = [], directories: [URL], latency: TimeInterval = 5) {
        (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        watches = directories.compactMap { PathWatch($0, on: queue) { [continuation] _ in continuation.yield() } }
        guard !trees.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<FolderSignals>.fromOpaque(info).takeUnretainedValue().continuation.yield()
        }
        let paths = trees.map(\.path) as CFArray
        guard let stream = FSEventStreamCreate(nil, callback, &context, paths, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot)) else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        events = stream
    }

    public static func stream(trees: [URL] = [], directories: [URL] = [], latency: TimeInterval = 5) -> AsyncStream<Void> {
        let signals = FolderSignals(trees: trees, directories: directories, latency: latency)
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let following = Task {
                while !Task.isCancelled {
                    await signals.next()
                    continuation.yield()
                }
            }
            continuation.onTermination = { _ in
                following.cancel()
                signals.cancel()
            }
        }
    }

    public func next() async {
        var iterator = changes.makeAsyncIterator()
        _ = await iterator.next()
    }

    public func cancel() {
        queue.sync {
            watches = []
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
