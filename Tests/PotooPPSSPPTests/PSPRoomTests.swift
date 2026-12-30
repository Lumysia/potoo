@testable import EngineStandIns
import Foundation
import PotooInterface
import PotooLoopback
import PotooPSP
import PotooTestSupport
import Synchronization
import Testing
@testable import PotooPPSSPP

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

@Suite(.serialized, .timeLimit(.minutes(1))) struct PSPRoomTests {
    private static let me = LANAddress(10, 13, 0, 2), friend = LANEndpoint(LANAddress(10, 13, 0, 1), 700)

    /// The engine's end of the socket.
    private struct Engine {
        let stream: LoopbackStream

        init(at path: String) throws {
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
            let fd = socket(AF_UNIX, Loopback.stream, 0)
            let joined = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
            try #require(joined == 0)
            stream = LoopbackStream(fd: fd, queue: DispatchQueue(label: "engine"))
        }

        func say(_ messages: PSPLanSocket.Message...) async throws {
            try await stream.send(messages.reduce(into: Data()) { $0 += $1.bytes })
        }

        /// Whole messages, as each is sent on its own and answered before the next.
        func hear() async throws -> PSPLanSocket.Message {
            var bytes = try #require(await stream.receive())
            while bytes.count < PSPLanSocket.Message.size(in: bytes) ?? .max { bytes += try #require(await stream.receive()) }
            return PSPLanSocket.Message(bytes)
        }
    }

    @Test func aGameOfItsOwnProcessReachesTheRoom() async throws {
        let lan = PSPLan(address: Self.me), path = PSPLanSocket.path(for: .random())
        let socket = try PSPLanSocket(lan, at: path)
        let engine = try Engine(at: path)

        try await engine.say(.init(.datagram, address: Self.friend.address.value, from: 5, to: 700, data: Data("hi".utf8)))
        var datagrams = lan.datagrams().makeAsyncIterator()
        #expect(await datagrams.next() == LANDatagram(from: LANEndpoint(Self.me, 5), to: Self.friend, payload: Data("hi".utf8)))
        await lan.deliver(LANDatagram(from: Self.friend, to: LANEndpoint(Self.me, 5), payload: Data("yo".utf8)))
        #expect(try await engine.hear() == .init(.datagram, address: Self.friend.address.value, from: 700, to: 5, data: Data("yo".utf8)))

        try await engine.say(.init(.open, stream: 1, address: Self.friend.address.value, from: 6, to: 700), .init(.data, stream: 1, data: Data("one".utf8)), .init(.close, stream: 1))
        var connections = lan.connections().makeAsyncIterator()
        let opened = try #require(await connections.next())
        #expect(opened.from == LANEndpoint(Self.me, 6) && opened.to == Self.friend)
        #expect(await opened.stream.receive() == Data("one".utf8))
        #expect(await opened.stream.receive() == nil)

        socket.end()
        #expect(await engine.stream.receive() == nil)
        #expect(await datagrams.next() == nil)
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test func whatAGameSaysBeforeItsAnswerIsKept() async throws {
        let lan = PSPLan(address: Self.me), path = PSPLanSocket.path(for: .random())
        let socket = try PSPLanSocket(lan, at: path)
        defer { socket.end() }
        let engine = try Engine(at: path)
        try await engine.say(.init(.datagram, address: Self.friend.address.value, from: 5, to: 700))
        var datagrams = lan.datagrams().makeAsyncIterator()
        _ = await datagrams.next()

        let accepted = Task { try await lan.connect(from: Self.friend, to: LANEndpoint(Self.me, 9)) }
        let question = try await engine.hear()
        #expect(question == .init(.open, stream: question.stream, address: Self.friend.address.value, from: 700, to: 9))
        try await engine.say(.init(.data, stream: 4, data: Data("early".utf8)), .init(.answer, stream: 4, address: question.stream))
        let stream = try await accepted.value
        #expect(await stream.receive() == Data("early".utf8))
        try await stream.send(Data("back".utf8))
        #expect(try await engine.hear() == .init(.data, stream: 4, data: Data("back".utf8)))
        await stream.close()
        #expect(try await engine.hear() == .init(.close, stream: 4))

        let refused = Task { try await lan.connect(from: Self.friend, to: LANEndpoint(Self.me, 10)) }
        try await engine.say(.init(.answer, address: engine.hear().stream))
        await #expect(throws: Reason.self) { _ = try await refused.value }
    }

    @Test func aSessionInARoomTellsTheEngineWhoItIsThere() async throws {
        let game = try PSPStandIn()
        defer { game.remove() }
        var plan = try game.plan("frame wait")
        let lan = LANPlan(address: Self.me, prefixLength: 16, server: LANAddress(10, 13, 255, 252), natCheck: [])
        plan.online = OnlineParameters(seat: 2, seats: SeatTable(room: "room", version: 1, seats: []), services: [.pspAdhoc], lan: lan)
        let runtime = game.runtime()
        #expect(await runtime.onlineServices(of: game.build) == [.pspAdhoc])
        var path = ""
        _ = try await game.play(plan, on: runtime) { event, session in
            guard case .playable = event else { return }
            let config = try Wire.decode(PSPApp.Config.self, from: Data(#require(game.read("config")).utf8))
            #expect(config.mac == "02:00:0a:0d:00:02")
            #expect(config.groupServer == "10.13.255.252")
            path = try #require(config.lan)
            #expect(FileManager.default.fileExists(atPath: path))
            #expect(await (session.lan() as? PSPLan)?.address == Self.me)
            try await session.send(.stop)
        }
        #expect(!path.isEmpty && !FileManager.default.fileExists(atPath: path))
        _ = try await game.play(game.plan("frame exit:0"), on: runtime)
        let alone = try Wire.decode(PSPApp.Config.self, from: Data(#require(game.read("config")).utf8))
        #expect(alone.lan == nil && alone.mac == nil && alone.groupServer == nil)
    }
}
