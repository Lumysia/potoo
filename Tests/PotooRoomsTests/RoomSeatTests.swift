import PotooInterface
import PotooTestSupport
import Testing
@testable import PotooRooms

@Suite(.timeLimit(.minutes(1))) struct RoomSeatTests {
    static func seat(_ name: String, build: RoomCompatibility = RoomsModuleTests.build) throws -> SeatRequest {
        SeatRequest(title: "0100000000020000", userSlot: .primary, account: try #require(Device.accounts[name]), name: name, compatibility: build)
    }

    static func open(on device: Device) async throws -> (id: RoomRef, pass: RoomPass) {
        let room = try await device.rooms.open(RoomsModuleTests.spec, as: RoomsModuleTests.mira)
        return (room.id, try #require(room.hosting?.pass))
    }

    @Test func aGuestSitsWithoutAGameAndEveryoneSeesWhoPlays() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira"), guest = await Device(board, name: "Ines"), late = await Device(board, name: "Kai")
        let (id, pass) = try await Self.open(on: host)
        let seated = try await guest.rooms.enter(.pass(pass), as: Self.seat("Ines"))
        #expect(seated.isSeated && seated.seat == 2 && seated.playing.isEmpty)
        #expect(seated.title == RoomsModuleTests.spec.title && seated.ownTitle == "0100000000020000")

        let game = TestSession(try await guest.rooms.online(in: id, with: RoomsModuleTests.build))
        try await guest.rooms.attach(game, to: id)
        try await eventually { await host.rooms.state(of: id)?.playing == [2] }
        _ = try await late.rooms.enter(.pass(pass), as: Self.seat("Kai"))
        try await eventually { await late.rooms.state(of: id)?.playing == [2] }

        game.end()
        try await eventually { await late.rooms.state(of: id)?.playing == [] }
        #expect(await guest.rooms.state(of: id)?.isSeated == true)
        #expect(await host.rooms.state(of: id)?.seats.seats.count == 3)
        await host.rooms.close(id)
    }

    @Test func everyoneSeesWhoIsInTheRoomsVoice() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira"), guest = await Device(board, name: "Ines"), late = await Device(board, name: "Kai")
        let (id, pass) = try await Self.open(on: host)
        _ = try await guest.rooms.enter(.pass(pass), as: Self.seat("Ines"))
        _ = try await guest.rooms.voiceLine(in: id)
        let line = try await host.rooms.voiceLine(in: id)
        try await eventually { await guest.rooms.state(of: id)?.talkers == [1, 2] }
        _ = try await late.rooms.enter(.pass(pass), as: Self.seat("Kai"))
        try await eventually { await late.rooms.state(of: id)?.talkers == [1, 2] }
        await line.leave()
        try await eventually { await late.rooms.state(of: id)?.talkers == [2] }
        try await host.rooms.silence(seat: 2, true, in: id)
        #expect(board.rooms.withLock { $0.values.first }?.silenced.withLock { $0.count } == 1)
        try await host.rooms.silence(seat: 2, false, in: id)
        #expect(board.rooms.withLock { $0.values.first }?.silenced.withLock { $0.isEmpty } == true)
        await guest.rooms.leave(id)
        try await eventually { await late.rooms.state(of: id)?.talkers == [] }
        await #expect(throws: Reason.notHost) { try await late.rooms.silence(seat: 1, true, in: id) }
        await #expect(throws: Reason.notFound) { try await host.rooms.silence(seat: 1, true, in: id) }
        await host.rooms.close(id)
    }

    @Test func whatCouldNotBeSentIsToldAgainAsItStandsThen() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira", repeatWait: .milliseconds(20)), guest = await Device(board, name: "Ines", repeatWait: .milliseconds(20))
        let (id, pass) = try await Self.open(on: host)
        _ = try await guest.rooms.enter(.pass(pass), as: Self.seat("Ines"))
        let room = try #require(board.rooms.withLock { $0.values.first })
        room.isFailing.withLock { $0 = true }
        let left = try await guest.rooms.voiceLine(in: id)
        await left.leave()
        _ = try await guest.rooms.voiceLine(in: id)
        _ = try await host.rooms.voiceLine(in: id)
        #expect(await host.rooms.state(of: id)?.talkers == [1])
        #expect(await guest.rooms.state(of: id)?.talkers == [])
        room.isFailing.withLock { $0 = false }
        try await eventually { await host.rooms.state(of: id)?.talkers == [1, 2] }
        try await eventually { await guest.rooms.state(of: id)?.talkers == [1, 2] }
        await host.rooms.close(id)
    }

    @Test func aSeatWhoseDeviceIsGoneIsFreedAndPlaysNoMore() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira"), guest = await Device(board, name: "Ines")
        let (id, pass) = try await Self.open(on: host)
        try await guest.rooms.attach(TestSession(try await guest.rooms.sit(.pass(pass), as: Self.seat("Ines"))), to: id)
        try await eventually { await host.rooms.state(of: id)?.playing == [2] }
        await guest.rooms.leave(id)
        try await eventually { await host.rooms.state(of: id)?.seats.seats.count == 1 }
        #expect(await host.rooms.state(of: id)?.playing == [])
        await host.rooms.close(id)
    }

    @Test func aGameThatNoLongerFitsTheRoomDoesNotStartInIt() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira"), guest = await Device(board, name: "Ines")
        let (id, pass) = try await Self.open(on: host)
        _ = try await guest.rooms.enter(.pass(pass), as: Self.seat("Ines"))
        let newer = RoomCompatibility(gameBuild: "lantern-2")
        for rooms in [host.rooms, guest.rooms] {
            do {
                _ = try await rooms.online(in: id, with: newer)
                Issue.record("A build that doesn't fit is refused")
            } catch {
                #expect(error.code == Reason.buildMismatch.code)
            }
            #expect(await rooms.state(of: id)?.isSeated == true)
        }
        await host.rooms.close(id)
        await #expect(throws: Reason.roomClosed) { try await host.rooms.online(in: id, with: RoomsModuleTests.build) }
    }

    @Test func aDeviceIsInOneRoomAtATime() async throws {
        let board = Switchboard()
        let mira = await Device(board, name: "Mira"), kai = await Device(board, name: "Kai"), ines = await Device(board, name: "Ines")
        let first = try await Self.open(on: mira), second = try await Self.open(on: kai)
        let seat = try Self.seat("Ines")

        await #expect(throws: Reason.hostingRoom.with(["room": second.id.rawValue])) { try await kai.rooms.enter(.pass(first.pass), as: Self.seat("Kai")) }

        let seated = try await ines.rooms.enter(.pass(first.pass), as: seat)
        #expect(try await ines.rooms.enter(.pass(first.pass), as: seat) == seated)

        await #expect(throws: (any Error).self) { try await ines.rooms.enter(.pass(second.pass), as: Self.seat("Ines", build: RoomCompatibility(gameBuild: "lantern-2"))) }
        #expect(await ines.rooms.joined() == [first.id], "a room that refuses leaves the one the player sits in")

        _ = try await ines.rooms.enter(.pass(second.pass), as: seat)
        #expect(await ines.rooms.joined() == [second.id])
        try await eventually { await mira.rooms.state(of: first.id)?.seats.seats.count == 1 }

        try await ines.rooms.attach(TestSession(try await ines.rooms.online(in: second.id, with: RoomsModuleTests.build)), to: second.id)
        await #expect(throws: Reason.gameRunning) { try await ines.rooms.enter(.pass(first.pass), as: seat) }
        await #expect(throws: Reason.gameRunning) { try await ines.rooms.open(RoomsModuleTests.spec, as: seat) }
        await mira.rooms.close(first.id)
        await kai.rooms.close(second.id)
    }
}

extension RoomsModule {
    func sit(_ entry: RoomEntry, as request: SeatRequest) async throws(Reason) -> OnlineParameters {
        try online(in: try await enter(entry, as: request).id, with: request.compatibility)
    }
}
