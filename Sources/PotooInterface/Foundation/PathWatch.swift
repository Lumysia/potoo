import Dispatch
import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Calls back when the file or folder at a path changes, until it is cancelled or let go. One
/// call can stand for many changes, so the reader looks at what is there now.
public final class PathWatch: Sendable {
    public enum Change: Sendable {
        /// The file's contents changed, or an entry of the folder came, went or was renamed.
        case contents
        /// What was watched left this path; a new file there needs a new watch.
        case gone
    }

    private nonisolated(unsafe) let source: any DispatchSourceProtocol

    /// Nil when nothing is at `url`.
    public init?(_ url: URL, on queue: DispatchQueue, _ changed: @escaping @Sendable (Change) -> Void) {
        guard let source = Self.source(url, queue, changed) else { return nil }
        self.source = source
        source.activate()
    }

    deinit {
        source.cancel()
    }

    public func cancel() {
        source.cancel()
    }

    #if canImport(Darwin)
    private static func source(_ url: URL, _ queue: DispatchQueue, _ changed: @escaping @Sendable (Change) -> Void) -> (any DispatchSourceProtocol)? {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let gone: DispatchSource.FileSystemEvent = [.rename, .delete, .revoke]
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: gone.union([.write, .extend]), queue: queue)
        source.setEventHandler { changed(source.data.isDisjoint(with: gone) ? .contents : .gone) }
        source.setCancelHandler { close(descriptor) }
        return source
    }
    #else
    private static func source(_ url: URL, _ queue: DispatchQueue, _ changed: @escaping @Sendable (Change) -> Void) -> (any DispatchSourceProtocol)? {
        let descriptor = inotify_init1(Int32(IN_NONBLOCK | IN_CLOEXEC))
        guard descriptor >= 0 else { return nil }
        let entries = IN_MODIFY | IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO
        let gone = UInt32(IN_MOVE_SELF | IN_DELETE_SELF)
        guard inotify_add_watch(descriptor, url.path, UInt32(entries) | gone) >= 0 else {
            close(descriptor)
            return nil
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler {
            let happened = events(from: descriptor)
            if happened != 0 { changed(happened & gone == 0 ? .contents : .gone) }
        }
        source.setCancelHandler { close(descriptor) }
        return source
    }

    private static func events(from descriptor: Int32) -> UInt32 {
        var happened: UInt32 = 0
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = read(descriptor, &buffer, buffer.count), count > 0 {
            var offset = 0
            while offset < count {
                let event = buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: inotify_event.self) }
                happened |= event.mask
                offset += MemoryLayout<inotify_event>.size + Int(event.len)
            }
        }
        return happened
    }
    #endif
}
