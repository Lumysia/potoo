import Foundation
import PotooAppModel
import PotooInterface
import PotooTestSupport
import Testing
@testable import PotooRooms

@MainActor @Suite(.timeLimit(.minutes(1))) struct HostSeatTests {
    static let ines = SeatRequest(title: "0100000000010000", userSlot: .primary, account: "00000000000000b2", name: "Ines", compatibility: RoomsModuleTests.build)

    @Test(arguments: [RoomState.Kind.friends, .public])
    func theHostIsInItsRoomAndCanStartFromTheMomentItOpens(_ kind: RoomState.Kind) async throws {
        let host = await Device(Switchboard(), name: "Mira")
        let room = kind == .public
            ? try await host.rooms.openPublic(RoomsModuleTests.spec, as: RoomsModuleTests.mira, consented: true)
            : try await host.rooms.open(RoomsModuleTests.spec, as: RoomsModuleTests.mira)

        #expect(room == (await host.rooms.state(of: room.id)))
        let lobby = try await lobby(of: room.id, on: host.rooms)
        #expect(lobby.seated == ["1 Mira"])
        #expect(lobby.status == .waitingForPlayers)
        #expect(lobby.start == .ready)
        let seat = try #require(room.seats.seat(1))
        #expect((seat.person.rawValue == host.me.person.description) == (kind != .public))
        #expect((seat.device.rawValue == host.me.device.description) == (kind != .public))
        await host.rooms.close(room.id)
    }

    @Test func aGuestWhoSatDownAndPlaysFirstLeavesTheHostItsSeatAndItsStart() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira")
        let guest = await Device(board, name: "Ines")
        let room = try await host.rooms.open(RoomsModuleTests.spec, as: RoomsModuleTests.mira)
        let guestOnline = try await guest.rooms.sit(.pass(try #require(room.hosting?.pass)), as: Self.ines)
        #expect(guestOnline.seats.seats.map(\.number) == [1, 2])
        let guestGame = TestSession(guestOnline)
        try await guest.rooms.attach(guestGame, to: room.id)

        let waiting = try await lobby(of: room.id, on: host.rooms)
        #expect(waiting.seated == ["1 Mira", "2 Ines"])
        #expect(waiting.status == .ready(players: 2))
        #expect(waiting.start == .ready)

        let hostOnline = try await host.rooms.online(in: room.id, with: RoomsModuleTests.build)
        #expect(hostOnline.seat == 1)
        #expect(hostOnline.seats.seats == guestOnline.seats.seats)
        let hostGame = TestSession(hostOnline)
        try await host.rooms.attach(hostGame, to: room.id)
        await hostGame.port.send(.init("hello".utf8), from: 9000, to: LANEndpoint(guestOnline.lan.address, 9000))
        await guestGame.port.send(.init("hi".utf8), from: 9000, to: LANEndpoint(hostOnline.lan.address, 9000))
        try await eventually { await guestGame.port.received.count == 1 }
        try await eventually { await hostGame.port.received.count == 1 }

        hostGame.end()
        try await eventually { await host.rooms.rooms[room.id]?.sessions.isEmpty == true }
        #expect(try await lobby(of: room.id, on: host.rooms).seated == ["1 Mira", "2 Ines"])
        await host.rooms.close(room.id)
    }

    @Test func theHostsGameConnectsToAGuestsGame() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira")
        let guest = await Device(board, name: "Ines")
        let room = try await host.rooms.open(RoomsModuleTests.spec, as: RoomsModuleTests.mira)
        let guestOnline = try await guest.rooms.sit(.pass(try #require(room.hosting?.pass)), as: Self.ines)
        let hostOnline = try await host.rooms.online(in: room.id, with: RoomsModuleTests.build)
        let hostGame = TestSession(hostOnline)
        let guestGame = TestSession(guestOnline)
        try await host.rooms.attach(hostGame, to: room.id)
        try await guest.rooms.attach(guestGame, to: room.id)

        await guestGame.port.listen(on: 11452)
        let toGuest = await hostGame.port.open(from: 50002, to: LANEndpoint(guestOnline.lan.address, 11452))
        try await toGuest.send(Data("connect".utf8))
        try await eventually { await guestGame.port.accepted.count == 1 }
        let accepted = try #require(await guestGame.port.accepted.first)
        #expect(accepted.from == LANEndpoint(hostOnline.lan.address, 50002))
        #expect(await accepted.stream.receive() == Data("connect".utf8))
        try await accepted.stream.send(Data("sync".utf8))
        #expect(await toGuest.receive() == Data("sync".utf8))
        await host.rooms.close(room.id)
    }

    private func lobby(of id: RoomRef, on rooms: RoomsModule) async throws -> RoomLobby {
        let state = try #require(await rooms.state(of: id))
        return RoomLobby(state: state, diagnostics: await rooms.diagnostics(of: id), session: nil)
    }
}

@MainActor private extension RoomLobby {
    var seated: [String] {
        places.compactMap { if case .taken(let seat, _) = $0 { "\(seat.number) \(seat.name)" } else { nil } }
    }
}
