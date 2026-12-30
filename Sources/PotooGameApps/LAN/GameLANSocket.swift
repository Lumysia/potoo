import Dispatch
import Foundation
import PotooInterface
import PotooLoopback
import PotooKeeping
import Synchronization

/// The room's network for a game that runs in a process of its own, over a socket the engine connects to. A message is six numbers of four bytes in the machine's order (length of the data, kind, stream, address, from port, to port), then the data.
package final class GameLANSocket: GameLANEngine, @unchecked Sendable {
    enum Kind: UInt32 {
        case datagram = 1, open, data, close, answer
    }

    struct Message: Equatable {
        static let headerSize = 24, longest = 1 << 20

        var kind: UInt32
        var stream: UInt32 = 0
        var address: UInt32 = 0
        var from: UInt16 = 0
        var to: UInt16 = 0
        var data = Data()

        init(_ kind: Kind, stream: UInt32 = 0, address: UInt32 = 0, from: UInt16 = 0, to: UInt16 = 0, data: Data = Data()) {
            (self.kind, self.stream, self.address, self.from, self.to, self.data) = (kind.rawValue, stream, address, from, to, data)
        }

        init(_ bytes: Data) {
            let fields = bytes.withUnsafeBytes { raw in (0..<6).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self) } }
            (kind, stream, address, from, to) = (fields[1], fields[2], fields[3], UInt16(truncatingIfNeeded: fields[4]), UInt16(truncatingIfNeeded: fields[5]))
            data = Data(bytes.dropFirst(Self.headerSize))
        }

        /// The whole message's, once its header has come.
        static func size(in bytes: Data) -> Int? {
            guard bytes.count >= headerSize else { return nil }
            return headerSize + Int(bytes.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        }

        var bytes: Data {
            [UInt32(data.count), kind, stream, address, UInt32(from), UInt32(to)].withUnsafeBytes { Data($0) } + data
        }
    }

    private struct State {
        var asked: [UInt32: CheckedContinuation<UInt32?, Never>] = [:]
        var next: UInt32 = 0
        var connection: LoopbackStream?
        var ended = false
    }

    let path: String
    private let lan: GameLAN
    private let state = Mutex(State())
    private let listening: DispatchSourceRead
    private let outgoing: AsyncStream<Data>
    private let sending: AsyncStream<Data>.Continuation

    package static func path(for session: SessionID) -> String {
        session.socketPath(named: "potoo-lan")
    }

    init(_ lan: GameLAN, at path: String) throws(Reason) {
        self.lan = lan
        self.path = path
        (outgoing, sending) = AsyncStream.makeStream(of: Data.self)
        guard let listener = Loopback.listener(at: path) else { throw Reason.unexpected.with(["step": "game-lan"]) }
        let queue = DispatchQueue(label: "potoo.game.lan")
        listening = DispatchSource.makeReadSource(fileDescriptor: listener, queue: queue)
        listening.setCancelHandler { _ = Loopback.close(listener) }
        listening.setEventHandler { [weak self] in
            guard let game = Loopback.accepted(on: listener) else { return }
            self?.connected(LoopbackStream(fd: game, queue: queue))
        }
        listening.resume()
    }

    /// Only the game's own process connects, once.
    private func connected(_ connection: LoopbackStream) {
        let isFirst = state.withLock { state in
            guard !state.ended, state.connection == nil else { return false }
            state.connection = connection
            return true
        }
        guard isFirst else { return }
        stopListening()
        lan.attach(self)
        let outgoing = outgoing
        Task {
            for await message in outgoing {
                guard (try? await connection.send(message)) != nil else { break }
            }
            await connection.close()
        }
        Task { [weak self] in
            var waiting = Data()
            reading: while let bytes = await connection.receive() {
                waiting.append(bytes)
                while let size = Message.size(in: waiting) {
                    guard size <= Message.headerSize + Message.longest else { break reading }
                    guard waiting.count >= size else { break }
                    self?.take(Message(waiting.prefix(size)))
                    waiting = Data(waiting.dropFirst(size))
                }
            }
            self?.end()
        }
    }

    private func take(_ message: Message) {
        let there = LANEndpoint(LANAddress(message.address), message.to)
        switch Kind(rawValue: message.kind) {
        case .datagram: lan.send(from: message.from, to: there, message.data)
        case .open: lan.open(message.stream, from: message.from, to: there)
        case .data: lan.send(on: message.stream, message.data)
        case .close: lan.send(on: message.stream, nil)
        case .answer:
            state.withLock { $0.asked.removeValue(forKey: message.address) }?.resume(returning: message.stream == 0 ? nil : message.stream)
        case nil: break
        }
    }

    func end() {
        let asked = state.withLock { state in
            defer { state.asked = [:] }
            state.ended = true
            return state.asked.values
        }
        for question in asked { question.resume(returning: nil) }
        stopListening()
        sending.finish()
        lan.end()
    }

    private func stopListening() {
        listening.cancel()
        try? FileManager.default.removeItem(atPath: path)
    }

    package func datagram(from: LANEndpoint, to port: UInt16, _ data: Data) {
        sending.yield(Message(.datagram, address: from.address.value, from: from.port, to: port, data: data).bytes)
    }

    package func accept(from: LANEndpoint, to port: UInt16) async -> UInt32? {
        await withCheckedContinuation { answer in
            let question = state.withLock { state -> UInt32? in
                guard !state.ended else { return nil }
                state.next += 1
                state.asked[state.next] = answer
                return state.next
            }
            guard let question else { return answer.resume(returning: nil) }
            sending.yield(Message(.open, stream: question, address: from.address.value, from: from.port, to: port).bytes)
        }
    }

    package func receive(_ stream: UInt32, _ data: Data) {
        for start in stride(from: 0, to: data.count, by: Message.longest) {
            sending.yield(Message(.data, stream: stream, data: Data(data.dropFirst(start).prefix(Message.longest))).bytes)
        }
    }

    package func closed(_ stream: UInt32) { sending.yield(Message(.close, stream: stream).bytes) }
}
