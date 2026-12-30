import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

final class LineServer: @unchecked Sendable {
    private let descriptor: Int32
    private let thread: Thread

    init(path: String, answersPerConnection longest: Int = .max, connected: @escaping @Sendable () -> Void = {}, answer: @escaping @Sendable (String) -> String) throws {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        #if canImport(Darwin)
        let listening = socket(AF_UNIX, SOCK_STREAM, 0)
        var on: Int32 = 1
        setsockopt(listening, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #else
        let listening = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        unlink(path)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listening, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard listening >= 0, bound == 0, listen(listening, 4) == 0 else { throw CocoaError(.fileWriteUnknown) }
        descriptor = listening
        thread = Thread {
            while true {
                let client = accept(listening, nil, nil)
                guard client >= 0 else { return }
                connected()
                #if canImport(Darwin)
                let flags: Int32 = 0
                #else
                let flags = Int32(MSG_NOSIGNAL)
                #endif
                var answers = 0
                while answers < longest {
                    var line: [UInt8] = []
                    var byte: UInt8 = 0
                    while recv(client, &byte, 1, 0) == 1, byte != 10 { line.append(byte) }
                    guard byte == 10 else { break }
                    let reply = Array((answer(String(decoding: line, as: UTF8.self)) + "\n").utf8)
                    guard reply.withUnsafeBytes({ send(client, $0.baseAddress, $0.count, flags) }) == reply.count else { break }
                    answers += 1
                }
                close(client)
            }
        }
        thread.start()
    }

    func stop() {
        shutdown(descriptor, Int32(SHUT_RDWR))
        close(descriptor)
    }
}
