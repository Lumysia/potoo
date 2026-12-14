import Foundation
import PotooInterface

/// How a room's network reaches the other seats: Burrow's room, addressed by seat.
protocol RoomLink: Sendable {
    /// Sends a frame to one seat, or to every other seat with nil.
    func send(_ frame: RoomFrame, to seat: Int?) async throws(Reason)
    func send(_ datagram: RoomDatagram, to seat: Int?)
}

/// One room's virtual LAN on this device: the game's datagrams and streams to and from the other
/// seats, streams to the room server on the host, and the NAT check and relay answers for the
/// game. It lives as long as the device is in the room; a game attaches while it runs.
actor RoomNetwork {
    private struct StreamKey: Hashable {
        var opener: Int
        var id: UInt32
    }

    private let link: any RoomLink
    private let server: (any RoomServer)?
    private var seat: Int?
    private var hostSeat = 1
    private var game: (port: any LANPort, plan: LANPlan, responder: any LANResponder, tasks: [Task<Void, Never>])?
    private var streams: [StreamKey: RoomStream] = [:]
    private var nextStream: UInt32 = 1
    private(set) var heard: [Int: Int] = [:]
    private(set) var sent: [Int: Int] = [:]

    /// `server` is the room server when this device hosts the room and runs one.
    init(link: any RoomLink, server: (any RoomServer)?) {
        self.link = link
        self.server = server
    }

    func seated(_ seat: Int, host: Int) {
        self.seat = seat
        hostSeat = host
    }

    func attach(_ port: any LANPort, plan: LANPlan, responder: any LANResponder) {
        detach()
        let sent = port.datagrams()
        let opened = port.connections()
        let datagrams = Task { [weak self] in
            for await datagram in sent { await self?.fromGame(datagram) }
        }
        let connections = Task { [weak self] in
            for await connection in opened { await self?.opened(connection) }
        }
        game = (port, plan, responder, [datagrams, connections])
    }

    func detach() {
        game?.tasks.forEach { $0.cancel() }
        game = nil
    }

    func close() async {
        detach()
        for stream in streams.values { await stream.end() }
        streams = [:]
    }


    private func fromGame(_ datagram: LANDatagram) async {
        guard let game else { return }
        if let routes = game.responder.fromGame(datagram) {
            await follow(routes)
            return
        }
        let to = datagram.to.address
        if to == game.plan.broadcast || to == LANAddress(UInt32.max) {
            send(datagram, to: nil, broadcast: true)
        } else if let target = RoomAddresses.seat(of: to), target != seat {
            send(datagram, to: target, broadcast: false)
        }
    }

    private func send(_ datagram: LANDatagram, to target: Int?, broadcast: Bool) {
        link.send(RoomDatagram(toPort: datagram.to.port, fromPort: datagram.from.port, broadcast: broadcast, payload: datagram.payload), to: target)
        if let target { sent[target, default: 0] += 1 }
    }

    private func follow(_ routes: [LANRoute]) async {
        for route in routes {
            switch route {
            case .game(let datagram):
                await game?.port.deliver(datagram)
            case .room(let datagram):
                if let target = RoomAddresses.seat(of: datagram.to.address), target != seat { send(datagram, to: target, broadcast: false) }
            }
        }
    }

    /// A datagram from another seat, which the caller has already checked isn't blocked.
    func received(_ datagram: RoomDatagram, from sender: Int) async {
        heard[sender, default: 0] += 1
        guard let game else { return }
        let to = datagram.broadcast ? game.plan.broadcast : game.plan.address
        let lan = LANDatagram(from: LANEndpoint(RoomAddresses.address(of: sender), datagram.fromPort), to: LANEndpoint(to, datagram.toPort), payload: datagram.payload)
        if let routes = game.responder.fromRoom(lan) {
            await follow(routes)
        } else {
            await game.port.deliver(lan)
        }
    }


    private func opened(_ connection: LANConnection) async {
        let to = connection.to
        if to.address == RoomAddresses.server, let server {
            await serve(connection.stream, port: to.port, on: server)
            return
        }
        let target = to.address == RoomAddresses.server ? hostSeat : RoomAddresses.seat(of: to.address)
        guard let target, target != seat, let mine = seat else {
            await connection.stream.close()
            return
        }
        let id = nextStream
        nextStream &+= 1
        let key = StreamKey(opener: mine, id: id)
        let stream = RoomStream(id: id, peer: target, opener: true, link: link)
        streams[key] = stream
        do {
            try await link.send(.open(stream: id, to: to, fromPort: connection.from.port), to: target)
        } catch {
            streams[key] = nil
            await connection.stream.close()
            return
        }
        splice(connection.stream, stream, key: key)
    }

    private func serve(_ game: any LANStream, port: UInt16, on server: any RoomServer) async {
        guard let upstream = try? await server.connect(port: port) else {
            await game.close()
            return
        }
        Task { await Splice.run(game, upstream) }
    }

    /// A stream frame from another seat.
    func received(_ frame: RoomFrame, from sender: Int) async {
        switch frame {
        case .notice:
            return
        case .open(let id, let to, let fromPort):
            await accept(id, from: sender, to: to, fromPort: fromPort)
        case .data(let id, let fromOpener, let bytes):
            streams[key(id, fromOpener: fromOpener, sender: sender)]?.arrive(bytes)
        case .finish(let id, let fromOpener):
            streams[key(id, fromOpener: fromOpener, sender: sender)]?.arrive(nil)
        case .close(let id, let fromOpener):
            if let stream = streams.removeValue(forKey: key(id, fromOpener: fromOpener, sender: sender)) { await stream.end() }
        }
    }

    private func key(_ id: UInt32, fromOpener: Bool, sender: Int) -> StreamKey {
        StreamKey(opener: fromOpener ? sender : seat ?? 0, id: id)
    }

    private func accept(_ id: UInt32, from sender: Int, to: LANEndpoint, fromPort: UInt16) async {
        let key = StreamKey(opener: sender, id: id)
        let stream = RoomStream(id: id, peer: sender, opener: false, link: link)
        let local: (any LANStream)?
        if to.address == RoomAddresses.server, let server {
            local = try? await server.connect(port: to.port)
        } else if let game, to.address == game.plan.address {
            local = try? await game.port.connect(from: LANEndpoint(RoomAddresses.address(of: sender), fromPort), to: to)
        } else {
            local = nil
        }
        guard let local else {
            try? await link.send(.close(stream: id, fromOpener: false), to: sender)
            return
        }
        streams[key] = stream
        splice(local, stream, key: key)
    }

    private func splice(_ local: any LANStream, _ remote: RoomStream, key: StreamKey) {
        Task { [weak self] in
            await Splice.run(local, remote)
            await self?.forget(key)
        }
    }

    private func forget(_ key: StreamKey) {
        streams[key] = nil
    }
}

/// A stream to another seat, carried in the room's messages.
final class RoomStream: LANStream {
    private let id: UInt32
    private let peer: Int
    private let opener: Bool
    private let link: any RoomLink
    private let inbox = ChunkInbox()

    init(id: UInt32, peer: Int, opener: Bool, link: any RoomLink) {
        self.id = id
        self.peer = peer
        self.opener = opener
        self.link = link
    }

    func arrive(_ bytes: Data?) {
        inbox.arrive(bytes)
    }

    func end() async {
        inbox.end()
    }

    func receive() async -> Data? {
        await inbox.receive()
    }

    func send(_ data: Data) async throws(Reason) {
        try await link.send(.data(stream: id, fromOpener: opener, data), to: peer)
    }

    func finish() async {
        try? await link.send(.finish(stream: id, fromOpener: opener), to: peer)
    }

    func close() async {
        inbox.end()
        try? await link.send(.close(stream: id, fromOpener: opener), to: peer)
    }
}

/// Copies two streams into each other until both ends finished, then closes both.
enum Splice {
    static func run(_ a: any LANStream, _ b: any LANStream) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await pump(a, into: b) }
            group.addTask { await pump(b, into: a) }
        }
        await a.close()
        await b.close()
    }

    private static func pump(_ from: any LANStream, into to: any LANStream) async {
        while let chunk = await from.receive() {
            guard (try? await to.send(chunk)) != nil else {
                await from.close()
                return
            }
        }
        await to.finish()
    }
}
