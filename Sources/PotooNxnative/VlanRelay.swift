import Foundation
import PotooInterface
import PotooLoopback
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// The engine's room hook (`DM_NETWORK=vlan`, `dm/host/net_vlan.h`): one UDP and one TCP port on
/// 127.0.0.1 that every game socket on the virtual LAN talks to, with a 12-byte header naming
/// the far end. This relay is the session's `LANPort`: it turns the header protocol into LAN
/// datagrams and streams and back. Every other local service on the device listens on the same
/// 127.0.0.1, so what comes from the room goes only to the ports the game says it has open.
final class VlanRelay: LANPort, @unchecked Sendable {
    enum Kind: UInt8 {
        case data = 0
        case connect = 1
        case hello = 2
        case log = 3
    }

    struct Header: Equatable {
        static let size = 12

        var kind: UInt8
        var address: UInt32
        var port: UInt16
        var localPort: UInt16

        var bytes: [UInt8] {
            [UInt8(ascii: "N"), UInt8(ascii: "V"), kind, 0]
                + withUnsafeBytes(of: address.bigEndian, Array.init)
                + withUnsafeBytes(of: port.bigEndian, Array.init)
                + withUnsafeBytes(of: localPort.bigEndian, Array.init)
        }

        init(_ kind: Kind, address: UInt32 = 0, port: UInt16 = 0, localPort: UInt16 = 0) {
            self.kind = kind.rawValue
            self.address = address
            self.port = port
            self.localPort = localPort
        }

        init?(_ bytes: ArraySlice<UInt8>) {
            guard bytes.count >= Self.size else { return nil }
            let b = Array(bytes.prefix(Self.size))
            guard b[0] == UInt8(ascii: "N"), b[1] == UInt8(ascii: "V") else { return nil }
            kind = b[2]
            address = b[4..<8].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            port = UInt16(b[8]) << 8 | UInt16(b[9])
            localPort = UInt16(b[10]) << 8 | UInt16(b[11])
        }
    }

    /// A port the game bound (UDP) or listens on (TCP): three bytes in its hello.
    struct OpenPort: Hashable {
        static let size = 3

        var transport: Int32
        var port: UInt16

        static func list(_ bytes: ArraySlice<UInt8>) -> Set<OpenPort> {
            Set(stride(from: bytes.startIndex, through: bytes.endIndex - size, by: size).compactMap { start in
                let transport: Int32? = switch bytes[start] {
                case 6: Loopback.stream
                case 17: Loopback.datagram
                default: nil
                }
                return transport.map { OpenPort(transport: $0, port: UInt16(bytes[start + 1]) << 8 | UInt16(bytes[start + 2])) }
            })
        }
    }

    static let announcementWait: TimeInterval = 2

    let plan: LANPlan
    let port: UInt16
    private let queue = DispatchQueue(label: "potoo.nxnative.vlan")
    private let udp: Int32
    private let listener: Int32
    private var sources: [DispatchSourceRead] = []
    private var inbox: UInt16 = 0
    private var open: Set<OpenPort> = []
    private var announced: [UInt16: LANEndpoint] = [:]
    private var accepted: [UInt16: Int32] = [:]
    private var stopped = false
    private let sent: AsyncStream<LANDatagram>
    private let sentContinuation: AsyncStream<LANDatagram>.Continuation
    private let opened: AsyncStream<LANConnection>
    private let openedContinuation: AsyncStream<LANConnection>.Continuation

    private init(plan: LANPlan, udp: Int32, listener: Int32) {
        self.plan = plan
        self.udp = udp
        self.listener = listener
        port = Loopback.localPort(of: udp)
        (sent, sentContinuation) = AsyncStream.makeStream(of: LANDatagram.self, bufferingPolicy: .bufferingNewest(1024))
        (opened, openedContinuation) = AsyncStream.makeStream(of: LANConnection.self)
    }

    /// Binds the relay's UDP and TCP port (the same number) and starts listening.
    static func start(_ plan: LANPlan) throws(Reason) -> VlanRelay {
        for _ in 0..<16 {
            guard let udp = Loopback.bound(Loopback.datagram, port: 0) else { break }
            guard let listener = Loopback.bound(Loopback.stream, port: Loopback.localPort(of: udp), reuse: true), listen(listener, 32) == 0 else {
                _ = Loopback.close(udp)
                continue
            }
            let relay = VlanRelay(plan: plan, udp: udp, listener: listener)
            relay.watch()
            return relay
        }
        throw Reason.unexpected.with(["step": "vlan-relay"])
    }

    private func watch() {
        Loopback.setNonBlocking(udp, true)
        Loopback.setNonBlocking(listener, true)
        let datagrams = DispatchSource.makeReadSource(fileDescriptor: udp, queue: queue)
        datagrams.setEventHandler { [weak self] in self?.readDatagrams() }
        datagrams.setCancelHandler { [udp] in _ = Loopback.close(udp) }
        let connections = DispatchSource.makeReadSource(fileDescriptor: listener, queue: queue)
        connections.setEventHandler { [weak self] in self?.acceptConnections() }
        connections.setCancelHandler { [listener] in _ = Loopback.close(listener) }
        sources = [datagrams, connections]
        sources.forEach { $0.resume() }
    }

    func stop() {
        queue.sync {
            guard !stopped else { return }
            stopped = true
            sources.forEach { $0.cancel() }
            accepted.values.forEach { _ = Loopback.close($0) }
            accepted = [:]
        }
        sentContinuation.finish()
        openedContinuation.finish()
    }

    func datagrams() -> AsyncStream<LANDatagram> { sent }
    func connections() -> AsyncStream<LANConnection> { opened }

    func deliver(_ datagram: LANDatagram) async {
        let bytes = Header(.data, address: datagram.from.address.value, port: datagram.from.port).bytes + datagram.payload
        queue.async { [self] in
            guard reaches(datagram.to.port, by: Loopback.datagram) else { return }
            Loopback.send(bytes, on: udp, to: datagram.to.port)
        }
    }

    func connect(from: LANEndpoint, to: LANEndpoint) async throws(Reason) -> any LANStream {
        let inbox = queue.sync { reaches(to.port, by: Loopback.stream) ? self.inbox : 0 }
        guard inbox != 0, let fd = Loopback.bound(Loopback.stream, port: 0) else { throw .notFound }
        let announcement = Header(.connect, address: from.address.value, port: from.port, localPort: Loopback.localPort(of: fd)).bytes
        queue.sync { Loopback.send(announcement, on: udp, to: inbox) }
        guard Loopback.dial(fd, port: to.port) else {
            _ = Loopback.close(fd)
            throw .notFound
        }
        return LoopbackStream(fd: fd, queue: queue)
    }

    /// Whether the game has this port open now, with what it said last already read.
    private func reaches(_ port: UInt16, by transport: Int32) -> Bool {
        guard !stopped else { return false }
        readDatagrams()
        return open.contains(OpenPort(transport: transport, port: port))
    }

    private func readDatagrams() {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            var from = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let size = withUnsafeMutablePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(udp, &buffer, buffer.count, 0, $0, &length) } }
            guard size >= 0 else { return }
            guard Loopback.isLoopback(from), let header = Header(buffer[0..<size]) else { continue }
            let fromPort = UInt16(bigEndian: from.sin_port)
            switch Kind(rawValue: header.kind) {
            case .data:
                let datagram = LANDatagram(from: LANEndpoint(plan.address, fromPort), to: LANEndpoint(LANAddress(header.address), header.port), payload: Data(buffer[Header.size..<size]))
                sentContinuation.yield(datagram)
            case .connect:
                let target = LANEndpoint(LANAddress(header.address), header.port)
                announced[header.localPort] = target
                pair(header.localPort)
                queue.asyncAfter(deadline: .now() + Self.announcementWait) { [weak self] in
                    if self?.announced[header.localPort] == target { self?.announced[header.localPort] = nil }
                }
            case .hello:
                inbox = fromPort
                open = OpenPort.list(buffer[Header.size..<size])
            case .log, nil:
                continue
            }
        }
    }

    private func acceptConnections() {
        while true {
            var from = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let fd = withUnsafeMutablePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(listener, $0, &length) } }
            guard fd >= 0 else { return }
            guard Loopback.isLoopback(from) else {
                _ = Loopback.close(fd)
                continue
            }
            let peer = UInt16(bigEndian: from.sin_port)
            accepted[peer] = fd
            pair(peer)
            queue.asyncAfter(deadline: .now() + Self.announcementWait) { [weak self] in self?.dropUnannounced(peer, fd: fd) }
        }
    }

    private func pair(_ gamePort: UInt16) {
        guard let target = announced[gamePort], let fd = accepted[gamePort] else { return }
        announced[gamePort] = nil
        accepted[gamePort] = nil
        openedContinuation.yield(LANConnection(from: LANEndpoint(plan.address, gamePort), to: target, stream: LoopbackStream(fd: fd, queue: queue)))
    }

    private func dropUnannounced(_ gamePort: UInt16, fd: Int32) {
        guard accepted[gamePort] == fd else { return }
        accepted[gamePort] = nil
        _ = Loopback.close(fd)
    }
}
