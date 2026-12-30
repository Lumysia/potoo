#if canImport(RoomServerKit)
import Foundation
import PotooInterface
import Testing
@testable import PotooRoomServer

@Suite(.serialized) struct EmbeddedRoomServerTests {
    static let lan = LANPlan(address: LANAddress(10, 13, 0, 2), prefixLength: 16, server: LANAddress(10, 13, 255, 252), natCheck: [LANAddress(10, 13, 255, 253), LANAddress(10, 13, 255, 254)])

    @Test func servesOneRoomAtATimeOnItsGamePort() async throws {
        let server = EmbeddedRoomServer()
        let room = RoomRef(rawValue: "room-1")
        try await server.start(RoomServerConfiguration(room: room, title: "0100000000010000", services: [.nex]))
        await #expect(throws: Reason.busy) { try await server.start(RoomServerConfiguration(room: RoomRef(rawValue: "room-2"), title: "0100000000010000", services: [.nex])) }
        await #expect(throws: Reason.notFound) { try await server.connect(from: LANEndpoint(LANAddress(10, 13, 0, 1), 50000), port: 80) }
        let stream = try await server.connect(from: LANEndpoint(LANAddress(10, 13, 0, 1), 50000), port: 443)
        try await stream.send(Data([0x16, 0x03, 0x01]))
        await stream.close()
        #expect(await server.matched().isEmpty)
        await server.stop()
        #expect(await !server.isRunning())
        await #expect(throws: Reason.roomServerNotRunning) { try await server.connect(from: LANEndpoint(LANAddress(10, 13, 0, 1), 50000), port: 443) }
    }

    @Test func answersTheNATCheckFromTheOtherAddress() throws {
        let responder = EmbeddedRoomServer().responder(for: Self.lan, services: [.nex])
        var request = Data([0, 0, 0, 2])
        request.append(Data(count: 12))
        let game = LANEndpoint(Self.lan.address, 50000)
        let routes = try #require(responder.fromGame(LANDatagram(from: game, to: LANEndpoint(Self.lan.natCheck[0], 10025), payload: request)))
        guard case .game(let reply) = try #require(routes.first) else { Issue.record("expected an answer to the game"); return }
        #expect(reply.to == game)
        #expect(reply.from == LANEndpoint(Self.lan.natCheck[1], 10125))
        #expect(reply.payload.prefix(4) == Data([0, 0, 0, 2]))
        #expect(responder.fromGame(LANDatagram(from: game, to: LANEndpoint(LANAddress(10, 13, 0, 1), 10025), payload: request)) == nil)
    }
}
#endif
