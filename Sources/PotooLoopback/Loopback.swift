import Foundation
import PotooInterface
import Synchronization
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum Loopback {
    #if canImport(Darwin)
    public static let datagram = SOCK_DGRAM
    public static let stream = SOCK_STREAM
    #else
    public static let datagram = Int32(SOCK_DGRAM.rawValue)
    public static let stream = Int32(SOCK_STREAM.rawValue)
    #endif

    public static func address(_ port: UInt16) -> sockaddr_in {
        var address = sockaddr_in()
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
        return address
    }

    public static func isLoopback(_ address: sockaddr_in) -> Bool {
        address.sin_addr.s_addr == UInt32(0x7F00_0001).bigEndian
    }

    public static func withAddress<T>(_ address: inout sockaddr_in, _ body: (UnsafeMutablePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    }

    public static func bound(_ type: Int32, port: UInt16, reuse: Bool = false) -> Int32? {
        let fd = socket(AF_INET, type, 0)
        guard fd >= 0 else { return nil }
        var on: Int32 = 1
        if reuse { setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size)) }
        #if canImport(Darwin)
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var address = address(port)
        guard withAddress(&address, { bind(fd, $0, $1) }) == 0 else {
            _ = close(fd)
            return nil
        }
        return fd
    }

    /// A listening socket for another process on this device, at a path in place of a port.
    public static func listener(at path: String) -> Int32? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let fd = socket(AF_UNIX, stream, 0)
        guard fd >= 0 else { return nil }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        setNonBlocking(fd, true)
        unlink(path)
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard bound == 0, listen(fd, 1) == 0 else {
            _ = close(fd)
            return nil
        }
        return fd
    }

    public static func accepted(on listener: Int32) -> Int32? {
        let fd = accept(listener, nil, nil)
        guard fd >= 0 else { return nil }
        #if canImport(Darwin)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        return fd
    }

    public static func localPort(of fd: Int32) -> UInt16 {
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let got = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) } }
        return got == 0 ? UInt16(bigEndian: address.sin_port) : 0
    }

    public static func setNonBlocking(_ fd: Int32, _ on: Bool) {
        let flags = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, on ? flags | O_NONBLOCK : flags & ~O_NONBLOCK)
    }

    public static func send(_ bytes: [UInt8], on fd: Int32, to port: UInt16) {
        var target = address(port)
        _ = withAddress(&target) { pointer, length in bytes.withUnsafeBytes { sendto(fd, $0.baseAddress, $0.count, 0, pointer, length) } }
    }

    public static func dial(_ fd: Int32, port: UInt16) -> Bool {
        var target = address(port)
        return withAddress(&target) { pointer, length in
            #if canImport(Darwin)
            Darwin.connect(fd, pointer, length)
            #else
            Glibc.connect(fd, pointer, length)
            #endif
        } == 0
    }

    public static func connect(to port: UInt16, queue: DispatchQueue) -> LoopbackStream? {
        guard let fd = bound(stream, port: 0) else { return nil }
        guard dial(fd, port: port) else {
            _ = close(fd)
            return nil
        }
        return LoopbackStream(fd: fd, queue: queue)
    }

    public static func close(_ fd: Int32) -> Int32 {
        #if canImport(Darwin)
        Darwin.close(fd)
        #else
        Glibc.close(fd)
        #endif
    }

    public static func write(_ fd: Int32, _ base: UnsafeRawPointer, _ count: Int) -> Int {
        #if canImport(Darwin)
        Darwin.send(fd, base, count, 0)
        #else
        Glibc.send(fd, base, count, Int32(MSG_NOSIGNAL))
        #endif
    }
}

public final class LoopbackStream: LANStream, @unchecked Sendable {
    private let fd: Int32
    private let queue: DispatchQueue
    private let source: DispatchSourceRead
    private let inbox = ChunkInbox()
    private let closed = Mutex(false)
    private static let emptying: Duration = .milliseconds(2)

    public init(fd: Int32, queue: DispatchQueue) {
        self.fd = fd
        self.queue = queue
        Loopback.setNonBlocking(fd, true)
        var on: Int32 = 1
        setsockopt(fd, Int32(IPPROTO_TCP), TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.readable() }
        source.resume()
    }

    deinit {
        guard !closed.withLock({ $0 }) else { return }
        source.cancel()
        _ = Loopback.close(fd)
    }

    private func readable() {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let size = read(fd, &buffer, buffer.count)
            if size > 0 {
                inbox.arrive(Data(buffer[0..<size]))
                continue
            }
            if size < 0, errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR { return }
            inbox.arrive(nil)
            source.cancel()
            return
        }
    }

    public func receive() async -> Data? {
        await inbox.receive()
    }

    public func send(_ data: Data) async throws(Reason) {
        var left = data[...]
        while !left.isEmpty {
            switch closed.withLock({ closed in closed ? .ended : write(left) }) {
            case .took(let count):
                left = left.dropFirst(count)
            case .full:
                do {
                    try await Task.sleep(for: Self.emptying)
                } catch {
                    throw .cancelled
                }
            case .ended:
                throw .sessionEnded
            }
        }
    }

    private enum Written {
        case took(Int), full, ended
    }

    private func write(_ data: Data) -> Written {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return .took(0) }
            while true {
                let written = Loopback.write(fd, base, raw.count)
                if written >= 0 { return .took(written) }
                if errno == EINTR { continue }
                return errno == EAGAIN || errno == EWOULDBLOCK ? .full : .ended
            }
        }
    }

    public func finish() async {
        closed.withLock { closed in
            if !closed { _ = shutdown(fd, Int32(SHUT_WR)) }
        }
    }

    public func close() async {
        let wasClosed = closed.withLock { closed in
            defer { closed = true }
            return closed
        }
        guard !wasClosed else { return }
        inbox.end()
        source.cancel()
        queue.async { [fd] in _ = Loopback.close(fd) }
    }
}
