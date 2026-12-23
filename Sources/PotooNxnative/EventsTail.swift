import Dispatch
import Foundation
import PotooInterface
import Synchronization

/// Reads the lines an engine adds to its events file, each once, as they are written.
final class EventsTail: Sendable {
    private let url: URL
    private let queue = DispatchQueue(label: "potoo.nxnative.events")
    private let deliver: @Sendable ([SessionLine]) -> Void
    private let offset = Mutex<UInt64>(0)
    private let watch = Mutex<PathWatch?>(nil)

    init(_ url: URL, deliver: @escaping @Sendable ([SessionLine]) -> Void) {
        self.url = url
        self.deliver = deliver
    }

    func start() {
        let watch = PathWatch(url, on: queue) { [weak self] _ in self?.drainNow() }
        self.watch.withLock { $0 = watch }
        queue.async { self.drainNow() }
    }

    func drain() {
        queue.sync { drainNow() }
    }

    func stop() {
        watch.withLock { $0?.cancel() }
        queue.sync {}
    }

    private func drainNow() {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        let start = offset.withLock { $0 }
        guard (try? handle.seek(toOffset: start)) != nil, let data = try? handle.readToEnd(), !data.isEmpty else { return }
        let (lines, consumed) = SessionLine.complete(in: data)
        offset.withLock { $0 = start + UInt64(consumed) }
        if !lines.isEmpty { deliver(lines) }
    }
}
