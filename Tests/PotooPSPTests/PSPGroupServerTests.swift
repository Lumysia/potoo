import Foundation
import PotooInterface
import Testing
@testable import PotooPSP

@Suite(.timeLimit(.minutes(1))) struct PSPGroupServerTests {
    private let server = PSPGroupServer()

    private struct Console {
        let address: LANAddress
        let stream: any LANStream
        var name = "Ana"
        var game = "ULUS10041"

        var card: Data { PSPNetworkAddress(of: address).bytes }
        var place: Data { withUnsafeBytes(of: address.value.bigEndian) { Data($0) } }
        var shownName: Data { padded(name, 128) }

        func login(as card: Data? = nil) async throws { try await stream.send(Data([1]) + (card ?? self.card) + shownName + padded(game, 9)) }
        func join(_ group: String) async throws { try await stream.send(Data([2]) + padded(group, 8)) }
        func say(_ opcode: UInt8) async throws { try await stream.send(Data([opcode])) }
    }

    private func console(_ seat: UInt8, name: String = "Ana", game: String = "ULUS10041") async throws -> Console {
        let address = LANAddress(10, 13, 0, seat)
        return Console(address: address, stream: try await server.connect(from: LANEndpoint(address, 40_000), port: PSPGroupServer.port), name: name, game: game)
    }

    private func start() async throws {
        try await server.start(RoomServerConfiguration(room: "room", title: "PSP-ULUS10041", services: [.pspAdhoc]))
    }

    @Test func playersInAGroupHearOfEachOther() async throws {
        try await start()
        let ana = try await console(1), ben = try await console(2, name: "Ben"), other = try await console(3, game: "ULES00001")
        for console in [ana, ben, other] { try await console.login() }
        try await ana.join("LOBBY")
        let made = try #require(await ana.stream.receive())
        #expect(made.first == 6 && made.count == 7)
        #expect(await server.matched().isEmpty)

        try await ben.say(4)
        #expect(await ben.stream.receive() == Data([4]) + padded("LOBBY", 8) + made.dropFirst())
        #expect(await ben.stream.receive() == Data([5]))
        try await other.say(4)
        #expect(await other.stream.receive() == Data([4]) + padded("LOBBY", 8) + made.dropFirst())
        #expect(await other.stream.receive() == Data([5]))

        try await ben.join("LOBBY")
        #expect(await ana.stream.receive() == Data([2]) + ben.shownName + ben.card + ben.place)
        #expect(await ben.stream.receive() == Data([2]) + ana.shownName + ana.card + ana.place)
        #expect(await ben.stream.receive() == made)
        #expect(await server.matched() == [.address(ana.address), .address(ben.address)])

        await ben.stream.close()
        #expect(await ana.stream.receive() == Data([3]) + ben.place)
        #expect(await server.matched().isEmpty)
    }

    @Test func aConsoleSpeaksOnlyForItself() async throws {
        try await start()
        let ana = try await console(1), ben = try await console(2)
        try await ben.login(as: ana.card)
        #expect(await ben.stream.receive() == nil)
        try await ana.login()
        try await ana.join("BAD-NAME")
        #expect(await ana.stream.receive() == nil)
    }

    @Test func messagesMayComeInPieces() async throws {
        try await start()
        let ana = try await console(1)
        let all = Data([0, 1]) + ana.card + ana.shownName + padded(ana.game, 9) + Data([4])
        for start in stride(from: 0, to: all.count, by: 7) { try await ana.stream.send(all.dropFirst(start).prefix(7)) }
        #expect(await ana.stream.receive() == Data([5]))
    }

    @Test func aConsoleThatComesBackTakesItsPlace() async throws {
        try await start()
        let before = try await console(1)
        try await before.login()
        try await before.join("LOBBY")
        _ = await before.stream.receive()
        let after = try await console(1)
        #expect(await before.stream.receive() == nil)
        try await after.login()
        try await after.say(4)
        #expect(await after.stream.receive() == Data([5]))
        await server.stop()
        #expect(await after.stream.receive() == nil)
    }
}

private func padded(_ text: String, _ size: Int) -> Data { Data(text.utf8) + Data(count: size - text.utf8.count) }
