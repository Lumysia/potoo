import Dispatch
import Foundation
import Synchronization

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

final class EventsTail: Sendable {
    private let url: URL
    private let queue: DispatchQueue
    private let deliver: @Sendable ([SessionLine]) -> Void
    private let offset = Mutex<UInt64>(0)
    private nonisolated(unsafe) let source: (any DispatchSourceProtocol)?

    init(_ url: URL, deliver: @escaping @Sendable ([SessionLine]) -> Void) {
        let queue = DispatchQueue(label: "potoo.nxnative.events")
        self.url = url
        self.queue = queue
        self.deliver = deliver
        self.source = Self.makeSource(url, queue: queue)
    }

    func start() {
        guard let source else { return }
        source.setEventHandler { [weak self] in
            Self.consumeSignal(source)
            self?.drainNow()
        }
        source.resume()
        queue.async { self.drainNow() }
    }

    func drain() {
        queue.sync { drainNow() }
    }

    func stop() {
        source?.cancel()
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

    #if canImport(Darwin)
    private static func makeSource(_ url: URL, queue: DispatchQueue) -> (any DispatchSourceProtocol)? {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.extend, .write], queue: queue)
        source.setCancelHandler { close(descriptor) }
        return source
    }

    private static func consumeSignal(_ source: any DispatchSourceProtocol) {}
    #else
    private static func makeSource(_ url: URL, queue: DispatchQueue) -> (any DispatchSourceProtocol)? {
        let descriptor = inotify_init1(Int32(IN_NONBLOCK | IN_CLOEXEC))
        guard descriptor >= 0 else { return nil }
        guard inotify_add_watch(descriptor, url.path, UInt32(IN_MODIFY)) >= 0 else {
            close(descriptor)
            return nil
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setCancelHandler { close(descriptor) }
        return source
    }

    private static func consumeSignal(_ source: any DispatchSourceProtocol) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while read(Int32(source.handle), &buffer, buffer.count) > 0 {}
    }
    #endif
}
