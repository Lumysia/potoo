import BurrowCore
import Foundation
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing
@testable import PotooRooms

@Suite(.timeLimit(.minutes(1))) struct RoomChatTests {
    static let spec = RoomSpec(title: "0100000000010000", gameName: "Lantern", compatibility: RoomsModuleTests.build, capacity: 4)

    private func enter(_ device: Device, _ name: String, _ room: RoomState) async throws {
        let pass = try #require(room.hosting?.pass)
        _ = try await device.rooms.enter(.pass(pass), as: SeatRequest(title: "0100000000010000", userSlot: .primary, account: try #require(Device.accounts[name]), name: name, compatibility: RoomsModuleTests.build))
    }

    private func bodies(_ device: Device, _ room: RoomRef) async -> [RoomLine.Body]? {
        await device.rooms.chat(of: room)?.lines.map(\.body)
    }

    @Test func everyoneInTheRoomReadsTheSameChatAndALatecomerReadsWhatWasSaid() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira"), guest = await Device(board, name: "Ines"), late = await Device(board, name: "Kai")
        let room = try await host.rooms.open(Self.spec, as: RoomsModuleTests.mira)
        try await enter(guest, "Ines", room)
        try await host.rooms.say(.text("aurora first"), in: room.id)
        try await eventually { await bodies(guest, room.id) == [.joined, .text("aurora first")] }
        try await guest.rooms.say(.text(" on my way "), in: room.id)
        try await guest.rooms.say(.phrase(.ready), in: room.id)
        let said: [RoomLine.Body] = [.joined, .text("aurora first"), .text("on my way"), .phrase(.ready)]
        try await eventually { await bodies(host, room.id) == said }
        try await eventually { await guest.rooms.chat(of: room.id)?.lines.map(\.delivery) == [.sent, .sent, .sent, .sent] }
        #expect(await bodies(guest, room.id) == said)
        #expect(await guest.rooms.chat(of: room.id)?.lines.map(\.isMine) == [true, false, true, true])
        #expect(await host.rooms.chat(of: room.id)?.unread == 2)
        await host.rooms.markChatRead(in: room.id)
        #expect(await host.rooms.chat(of: room.id)?.unread == 0)

        try await enter(late, "Kai", room)
        try await eventually { await bodies(late, room.id) == said + [.joined] }
        #expect(await late.rooms.chat(of: room.id)?.unread == 0)

        await guest.rooms.leave(room.id)
        #expect(await guest.rooms.chat(of: room.id) == nil)
        try await eventually { await bodies(late, room.id) == said + [.joined, .left] }
        #expect(await late.rooms.chat(of: room.id)?.lines.last?.author.name == "Ines")

        await host.rooms.close(room.id)
        #expect(await host.rooms.chat(of: room.id) == nil)
        try await eventually { await late.rooms.chat(of: room.id) == nil }
        await #expect(throws: Reason.roomClosed) { try await late.rooms.say(.text("hello?"), in: room.id) }
    }

    @Test func aLineTheHostNeverTookFailsAndGoesOnceWhenSentAgain() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira"), guest = await Device(board, name: "Ines", sayWait: .milliseconds(200))
        let room = try await host.rooms.open(Self.spec, as: RoomsModuleTests.mira)
        try await enter(guest, "Ines", room)
        let line = try #require(board.rooms.withLock { $0.values.first })
        line.isDropping.withLock { $0 = true }
        try await guest.rooms.say(.text("anyone?"), in: room.id)
        #expect(await guest.rooms.chat(of: room.id)?.lines.last?.delivery == .sending)
        try await eventually { await guest.rooms.chat(of: room.id)?.lines.last?.delivery == .failed }

        line.isDropping.withLock { $0 = false }
        let failed = try #require(await guest.rooms.chat(of: room.id)?.lines.last)
        try await guest.rooms.sayAgain(failed.id, in: room.id)
        try await eventually { await guest.rooms.chat(of: room.id)?.lines.last?.delivery == .sent }
        #expect(await bodies(host, room.id) == [.joined, .text("anyone?")])
        await #expect(throws: Reason.notFound) { try await guest.rooms.sayAgain(failed.id, in: room.id) }
    }

    @Test func aBlockedPersonsLinesAreHiddenThoughTheHostCarriesThem() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira"), guest = await Device(board, name: "Ines"), blocked = await Device(board, name: "Kai")
        let room = try await host.rooms.open(Self.spec, as: RoomsModuleTests.mira)
        try await enter(guest, "Ines", room)
        try await enter(blocked, "Kai", room)
        try await eventually { await guest.rooms.state(of: room.id)?.seats.seats.count == 3 }
        try await blocked.rooms.say(.text("first"), in: room.id)
        try await eventually { await bodies(guest, room.id) == [.joined, .joined, .text("first")] }
        try await guest.rooms.block(seat: 3, in: room.id)
        #expect(await bodies(guest, room.id) == [.joined])
        try await blocked.rooms.say(.text("second"), in: room.id)
        try await host.rooms.say(.text("third"), in: room.id)
        try await eventually { await bodies(guest, room.id) == [.joined, .text("third")] }
    }

    @Test func onlySeatsGetTheChatAndOnlyTheHostSpeaksForTheRoom() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira"), guest = await Device(board, name: "Ines")
        let room = try await host.rooms.open(Self.spec, as: RoomsModuleTests.mira)
        try await enter(guest, "Ines", room)
        let line = try #require(board.rooms.withLock { $0.values.first })
        let visitor = try await line.admit(await Fresh.peer(), by: line.ticket)
        let heard = Task { () -> [RoomNotice] in
            var notices: [RoomNotice] = []
            for await packet in visitor.messages { if case .notice(let notice) = RoomFrame(packet.bytes) { notices.append(notice) } }
            return notices
        }
        let forged = SaidLine(number: 99, id: UUID(), author: RoomLine.Author(person: "mira", device: "mira", name: "Mira"), body: .text("forged"), sent: Date())
        try await visitor.send(try RoomFrame.notice(.said(forged)).bytes, to: .everyone)
        try await visitor.send(try RoomFrame.notice(.say(UUID(), .text("let me in"))).bytes, to: .member(visitor.host))
        try await host.rooms.say(.text("just us"), in: room.id)
        try await eventually { await bodies(guest, room.id) == [.joined, .text("just us")] }
        #expect(await bodies(host, room.id) == [.joined, .text("just us")])
        await visitor.leave()
        #expect(!(await heard.value).contains { if case .said = $0 { true } else { false } })
    }
}
