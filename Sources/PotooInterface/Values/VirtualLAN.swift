import Foundation

/// An IPv4 address on a room's virtual LAN.
public struct LANAddress: Codable, Hashable, Comparable, Sendable, CustomStringConvertible {
    public var value: UInt32

    public init(_ value: UInt32) {
        self.value = value
    }

    public init(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) {
        value = UInt32(a) << 24 | UInt32(b) << 16 | UInt32(c) << 8 | UInt32(d)
    }

    public var description: String {
        [24, 16, 8, 0].map { String(value >> UInt32($0) & 0xFF) }.joined(separator: ".")
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.value < rhs.value }
}

/// An address and port on a room's virtual LAN.
public struct LANEndpoint: Codable, Hashable, Sendable, CustomStringConvertible {
    public var address: LANAddress
    public var port: UInt16

    public init(_ address: LANAddress, _ port: UInt16) {
        self.address = address
        self.port = port
    }

    public var description: String { "\(address):\(port)" }
}

/// One datagram on the virtual LAN, as a game sends or receives it.
public struct LANDatagram: Hashable, Sendable {
    public var from: LANEndpoint
    public var to: LANEndpoint
    public var payload: Data

    public init(from: LANEndpoint, to: LANEndpoint, payload: Data) {
        self.from = from
        self.to = to
        self.payload = payload
    }
}

/// What a session's virtual LAN looks like to its game: its own address, the network's prefix,
/// and where the room server and the NAT check's two servers are.
public struct LANPlan: Codable, Hashable, Sendable {
    public var address: LANAddress
    public var prefixLength: Int
    /// The room server's address; nil when the host runs none.
    public var server: LANAddress?
    /// The NAT check's first and second server, which every device answers for its own game.
    public var natCheck: [LANAddress]

    public init(address: LANAddress, prefixLength: Int, server: LANAddress?, natCheck: [LANAddress]) {
        self.address = address
        self.prefixLength = prefixLength
        self.server = server
        self.natCheck = natCheck
    }

    public var mask: UInt32 { prefixLength == 0 ? 0 : UInt32.max << UInt32(32 - prefixLength) }
    public var broadcast: LANAddress { LANAddress(address.value | ~mask) }

    public func contains(_ other: LANAddress) -> Bool {
        other.value & mask == address.value & mask
    }
}

/// A byte stream between two ends on the virtual LAN, a TCP connection's role. Sending after
/// `finish` or `close` fails; `receive` returns nil once the other end finished or the stream
/// closed.
public protocol LANStream: Sendable {
    func receive() async -> Data?
    func send(_ data: Data) async throws(Reason)
    /// Ends this side's sending; the other side reads the end after the bytes already sent.
    func finish() async
    /// Ends the stream both ways at once.
    func close() async
}

/// A stream a game opened, with the two ends it named.
public struct LANConnection: Sendable {
    public var from: LANEndpoint
    public var to: LANEndpoint
    public var stream: any LANStream

    public init(from: LANEndpoint, to: LANEndpoint, stream: any LANStream) {
        self.from = from
        self.to = to
        self.stream = stream
    }
}

/// A running game's side of the virtual LAN. The rooms module carries what the game sends to
/// the other seats and hands it what they send, without knowing how the engine reaches it.
public protocol LANPort: Sendable {
    /// What the game sends, until the session ends. One reader.
    func datagrams() -> AsyncStream<LANDatagram>
    /// Hands the game a datagram from the LAN.
    func deliver(_ datagram: LANDatagram) async
    /// Streams the game opens, until the session ends. One reader.
    func connections() -> AsyncStream<LANConnection>
    /// Opens a stream to the game's `to` on behalf of `from` elsewhere on the LAN; throws
    /// `notFound` when nothing in the game listens there.
    func connect(from: LANEndpoint, to: LANEndpoint) async throws(Reason) -> any LANStream
}

/// What the room server's library answers for a device's own game: the NAT check and the
/// relay an NPLN game uses for its ICE step. Each returns nil for a datagram that isn't its
/// own, which then travels the LAN as usual.
public protocol LANResponder: Sendable {
    func fromGame(_ datagram: LANDatagram) -> [LANRoute]?
    func fromRoom(_ datagram: LANDatagram) -> [LANRoute]?
}

/// Where a responder's answer goes.
public enum LANRoute: Hashable, Sendable {
    case game(LANDatagram)
    case room(LANDatagram)
}
