import Foundation
import PotooInterface

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

package struct ControlSocket: Sendable {
    let path: String

    init(path: String) {
        self.path = path
    }

    init(session: SessionID, in folder: URL = FileManager.default.temporaryDirectory) {
        path = session.socketPath(named: "potoo", in: folder)
    }

    func ask(_ request: String, patience: Duration = ControlLine.patience) async -> String? {
        let path = path
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: try? ControlConnection(path, patience: patience).ask(request))
            }
        }
    }

    func remove() {
        unlink(path)
    }
}

/// A control connection that stays open, for what is said many times a second.
final class KeptControl: @unchecked Sendable {
    private let path: String
    private let queue = DispatchQueue(label: "app.potoo.control", qos: .userInteractive)
    private var connection: ControlConnection?

    init(path: String) {
        self.path = path
    }

    func ask(_ request: String) async -> String? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.exchange(request)) }
        }
    }

    /// The game may have closed the connection meanwhile, and then a new one gets the answer.
    private func exchange(_ request: String) -> String? {
        if let connection {
            do { return try connection.ask(request) } catch {
                self.connection = nil
                guard error == .closed else { return nil }
            }
        }
        guard let fresh = try? ControlConnection(path, patience: ControlLine.patience), let answer = try? fresh.ask(request) else { return nil }
        connection = fresh
        return answer
    }
}

private final class ControlConnection {
    enum Failure: Error {
        case closed
        case silent
    }

    private let descriptor: Int32
    #if canImport(Darwin)
    private static let flags: Int32 = 0
    private static let stream = SOCK_STREAM
    #else
    private static let flags = Int32(MSG_NOSIGNAL)
    private static let stream = Int32(SOCK_STREAM.rawValue)
    #endif

    init(_ path: String, patience: Duration) throws(Failure) {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { throw .closed }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        descriptor = socket(AF_UNIX, Self.stream, 0)
        guard descriptor >= 0 else { throw .closed }
        #if canImport(Darwin)
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
        var limit = timeval(tv_sec: .init(patience.components.seconds), tv_usec: .init(patience.components.attoseconds / 1_000_000_000_000))
        for direction in [SO_RCVTIMEO, SO_SNDTIMEO] {
            setsockopt(descriptor, SOL_SOCKET, direction, &limit, socklen_t(MemoryLayout<timeval>.size))
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { throw .closed }
    }

    deinit { if descriptor >= 0 { close(descriptor) } }

    func ask(_ request: String) throws(Failure) -> String {
        let line = Array((request + "\n").utf8)
        var sent = 0
        while sent < line.count {
            let count = line[sent...].withUnsafeBytes { send(descriptor, $0.baseAddress, $0.count, Self.flags) }
            guard count > 0 else { throw Self.failure }
            sent += count
        }
        var reply: [UInt8] = []
        while !reply.suffix(2).elementsEqual([10, 10]) {
            var count = 0
            reply.append(contentsOf: [UInt8](unsafeUninitializedCapacity: 1 << 12) { buffer, filled in
                count = recv(descriptor, buffer.baseAddress, buffer.count, 0)
                filled = max(0, count)
            })
            guard count > 0 else { throw count == 0 ? .closed : Self.failure }
        }
        return String(decoding: reply.dropLast(), as: UTF8.self)
    }

    private static var failure: Failure { errno == EAGAIN || errno == EWOULDBLOCK ? .silent : .closed }
}
