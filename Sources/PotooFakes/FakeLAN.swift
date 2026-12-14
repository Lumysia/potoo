import Foundation
import PotooInterface
import Synchronization

/// One end of an in-memory stream; `pair()` makes two ends joined to each other.
public final class MemoryLANStream: LANStream {
    private let inbox = ChunkInbox()
    private let peer = Mutex<MemoryLANStream?>(nil)
    private let sending = Mutex(true)

    private init() {}

    public static func pair() -> (MemoryLANStream, MemoryLANStream) {
        let a = MemoryLANStream()
        let b = MemoryLANStream()
        a.peer.withLock { $0 = b }
        b.peer.withLock { $0 = a }
        return (a, b)
    }

    public func receive() async -> Data? {
        await inbox.receive()
    }

    public func send(_ data: Data) async throws(Reason) {
        guard sending.withLock({ $0 }), let peer = peer.withLock({ $0 }) else { throw .sessionEnded }
        peer.inbox.arrive(data)
    }

    public func finish() async {
        guard sending.withLock({ open in defer { open = false }; return open }) else { return }
        peer.withLock { $0 }?.inbox.arrive(nil)
    }

    public func close() async {
        await finish()
        inbox.end()
        peer.withLock { $0 }?.inbox.end()
    }
}

/// A pretend game's side of a room's virtual LAN. Tests make the game send datagrams and open
/// streams, and read what reached it.
public actor FakeLANPort: LANPort {
    public nonisolated let plan: LANPlan
    private let outgoing = EventHub<LANDatagram>()
    private let opened = EventHub<LANConnection>()
    public private(set) var received: [LANDatagram] = []
    public private(set) var accepted: [LANConnection] = []
    private var listening: Set<UInt16> = []

    public init(plan: LANPlan) {
        self.plan = plan
    }

    public nonisolated func datagrams() -> AsyncStream<LANDatagram> { outgoing.subscribe() }
    public nonisolated func connections() -> AsyncStream<LANConnection> { opened.subscribe() }

    public func deliver(_ datagram: LANDatagram) {
        received.append(datagram)
    }

    public func connect(from: LANEndpoint, to: LANEndpoint) throws(Reason) -> any LANStream {
        guard to.address == plan.address, listening.contains(to.port) else { throw .notFound }
        let (game, lan) = MemoryLANStream.pair()
        accepted.append(LANConnection(from: from, to: to, stream: game))
        return lan
    }

    /// The game sends a datagram from one of its ports.
    public func send(_ payload: Data, from port: UInt16, to: LANEndpoint) {
        outgoing.send(LANDatagram(from: LANEndpoint(plan.address, port), to: to, payload: payload))
    }

    /// The game listens for streams on a port.
    public func listen(on port: UInt16) {
        listening.insert(port)
    }

    /// The game opens a stream and gets its end of it.
    public func open(from port: UInt16, to: LANEndpoint) -> any LANStream {
        let (game, lan) = MemoryLANStream.pair()
        opened.send(LANConnection(from: LANEndpoint(plan.address, port), to: to, stream: lan))
        return game
    }

    func end() {
        outgoing.finish()
        opened.finish()
    }
}
