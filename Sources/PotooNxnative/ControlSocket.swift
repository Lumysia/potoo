import Crypto
import Foundation
import PotooInterface

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Short, since a socket's address holds little more than a hundred bytes.
package struct ControlSocket: Sendable {
    let path: String

    init(path: String) {
        self.path = path
    }

    init(session: SessionID, in folder: URL = FileManager.default.temporaryDirectory) {
        path = Self.path(of: session, named: "potoo", in: folder)
    }

    package static func path(of session: SessionID, named kind: String, in folder: URL = FileManager.default.temporaryDirectory) -> String {
        let name = SHA256.hash(data: Data(session.rawValue.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent("\(kind)-\(name).sock").path
    }

    func ask(_ request: String, patience: Duration = ControlLine.patience) async -> String? {
        let path = path
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: Self.exchange(request, at: path, patience: patience))
            }
        }
    }

    func remove() {
        unlink(path)
    }

    private static func exchange(_ request: String, at path: String, patience: Duration) -> String? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        #if canImport(Darwin)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        #else
        let descriptor = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        #if canImport(Darwin)
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let flags: Int32 = 0
        #else
        let flags = Int32(MSG_NOSIGNAL)
        #endif
        var limit = timeval(tv_sec: .init(patience.components.seconds), tv_usec: .init(patience.components.attoseconds / 1_000_000_000_000))
        for direction in [SO_RCVTIMEO, SO_SNDTIMEO] {
            setsockopt(descriptor, SOL_SOCKET, direction, &limit, socklen_t(MemoryLayout<timeval>.size))
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { return nil }
        let line = Array((request + "\n").utf8)
        var sent = 0
        while sent < line.count {
            let count = line[sent...].withUnsafeBytes { send(descriptor, $0.baseAddress, $0.count, flags) }
            guard count > 0 else { return nil }
            sent += count
        }
        var reply: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while !reply.suffix(2).elementsEqual([10, 10]) {
            let count = buffer.withUnsafeMutableBytes { recv(descriptor, $0.baseAddress, $0.count, 0) }
            guard count > 0 else { return nil }
            reply.append(contentsOf: buffer[..<count])
        }
        return String(decoding: reply.dropLast(), as: UTF8.self)
    }
}
