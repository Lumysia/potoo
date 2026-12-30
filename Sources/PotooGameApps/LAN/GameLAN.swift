import Foundation
import PotooInterface
import Synchronization

/// The running engine, as the room's network reaches it.
package protocol GameLANEngine: Sendable {
    func datagram(from: LANEndpoint, to port: UInt16, _ data: Data)
    /// The number the engine gives the stream; nil when nothing in the game listens there.
    func accept(from: LANEndpoint, to port: UInt16) async -> UInt32?
    func receive(_ stream: UInt32, _ data: Data)
    func closed(_ stream: UInt32)
}

/// A game's side of a room's LAN. The engine numbers its streams, whoever opened them.
package final class GameLAN: LANPort {
    private struct State {
        var engine: (any GameLANEngine)?
        var streams: [UInt32: ChunkInbox] = [:]
        /// What came for a stream whose number isn't told yet, kept while the engine is asked for one.
        var early: [UInt32: [Data?]] = [:]
        var asking = 0
        var ended = false
    }

    package let address: LANAddress
    private let state = Mutex(State())
    private let sent: AsyncStream<LANDatagram>
    private let sending: AsyncStream<LANDatagram>.Continuation
    private let opened: AsyncStream<LANConnection>
    private let opening: AsyncStream<LANConnection>.Continuation

    package init(address: LANAddress) {
        self.address = address
        (sent, sending) = AsyncStream.makeStream(of: LANDatagram.self, bufferingPolicy: .bufferingNewest(1024))
        (opened, opening) = AsyncStream.makeStream(of: LANConnection.self)
    }

    package func attach(_ engine: any GameLANEngine) {
        state.withLock { if !$0.ended { $0.engine = engine } }
    }

    package func end() {
        let streams = state.withLock { state in
            defer { state = State(ended: true) }
            return state.streams.values
        }
        for stream in streams { stream.arrive(nil) }
        sending.finish()
        opening.finish()
    }

    package func datagrams() -> AsyncStream<LANDatagram> { sent }
    package func connections() -> AsyncStream<LANConnection> { opened }

    package func deliver(_ datagram: LANDatagram) async {
        engine?.datagram(from: datagram.from, to: datagram.to.port, datagram.payload)
    }

    package func connect(from: LANEndpoint, to: LANEndpoint) async throws(Reason) -> any LANStream {
        let engine = state.withLock { state in
            if state.engine != nil { state.asking += 1 }
            return state.engine
        }
        guard let engine else { throw .notFound }
        let number = await engine.accept(from: from, to: to.port)
        let stream = state.withLock { state -> Stream? in
            state.asking -= 1
            defer { if state.asking <= 0 { state.early = [:] } }
            guard let number, !state.ended else { return nil }
            let inbox = ChunkInbox(), early = state.early.removeValue(forKey: number) ?? []
            for chunk in early { inbox.arrive(chunk) }
            if early.last != .some(nil) { state.streams[number] = inbox }
            return Stream(number: number, inbox: inbox, engine: engine, lan: self)
        }
        guard let stream else { throw .notFound }
        return stream
    }

    package func send(from port: UInt16, to: LANEndpoint, _ data: Data) {
        sending.yield(LANDatagram(from: LANEndpoint(address, port), to: to, payload: data))
    }

    package func open(_ number: UInt32, from port: UInt16, to: LANEndpoint) {
        let inbox = ChunkInbox()
        let engine = state.withLock { state in
            if state.engine != nil { state.streams[number] = inbox }
            return state.engine
        }
        guard let engine else { return }
        opening.yield(LANConnection(from: LANEndpoint(address, port), to: to, stream: Stream(number: number, inbox: inbox, engine: engine, lan: self)))
    }

    /// Nil when the engine ends the stream.
    package func send(on number: UInt32, _ data: Data?) {
        state.withLock { state in
            guard let inbox = data == nil ? state.streams.removeValue(forKey: number) : state.streams[number] else {
                if state.asking > 0 { state.early[number, default: []].append(data) }
                return
            }
            inbox.arrive(data)
        }
    }

    private var engine: (any GameLANEngine)? { state.withLock { $0.engine } }

    private func close(_ number: UInt32) -> Bool {
        state.withLock { $0.streams.removeValue(forKey: number) != nil }
    }

    private struct Stream: LANStream {
        let number: UInt32
        let inbox: ChunkInbox
        let engine: any GameLANEngine
        let lan: GameLAN

        func receive() async -> Data? { await inbox.receive() }

        func send(_ data: Data) async throws(Reason) { engine.receive(number, data) }

        /// The engine's streams end both ways at once.
        func finish() async {
            if lan.close(number) { engine.closed(number) }
            inbox.arrive(nil)
        }

        func close() async {
            await finish()
            inbox.end()
        }
    }
}
