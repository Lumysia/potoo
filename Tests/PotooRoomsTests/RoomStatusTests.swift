import BurrowCore
import BurrowFake
import PotooFakes
import PotooInterface
import PotooTestSupport
import Synchronization
import Testing
@testable import PotooRooms

@Suite(.timeLimit(.minutes(1))) struct RoomStatusTests {
    @Test func anAllFriendsRoomIsListedFromOpenThroughPlayToClose() async throws {
        let host = await Device(Switchboard(), name: "Mira")
        let seen = Watched()
        let data = await MainActor.run { host.burrow.burrow.data }
        try await data.register(DataKinds.all)
        let entries = data.entries(of: RoomsModule.roomStatus)
        let watcher = Task {
            for await list in entries { seen.set(list.map(\.value)) }
        }
        defer { watcher.cancel() }
        let current = { seen.first }

        let room = try await host.rooms.open(RoomsModuleTests.spec, as: RoomsModuleTests.mira)
        try await eventually { current()?.room == room.id }
        #expect(current()?.phase == .waiting && current()?.players == 1 && current()?.capacity == 3 && current()?.title == RoomsModuleTests.spec.title)

        let online = try await host.rooms.online(in: room.id, with: RoomsModuleTests.build)
        let game = TestSession(online)
        try await host.rooms.attach(game, to: room.id)
        #expect(current()?.phase == .waiting, "the game is still getting ready")
        game.becomePlayable()
        try await eventually { current()?.phase == .playing }

        try await host.rooms.setAccess(.inviteOnly, of: room.id)
        try await eventually { current() == nil }
        try await host.rooms.setAccess(.allFriends, of: room.id)
        try await eventually { current()?.phase == .playing }

        await host.rooms.close(room.id)
        try await eventually { current() == nil }
    }

    @Test func aRoomMyOtherDeviceHostsIsListedAndJoinableAndMyOwnIsNot() async throws {
        let board = Switchboard()
        let mac = await Device(board, name: "Mira")
        let other = PeerDevice(person: mac.me.person, device: await Fresh.peer().device)
        try await mac.burrow.burrow.data.register(DataKinds.all)
        let tablet = RoomsModule(server: FakeRoomServer(), records: mac.records)
        await tablet.connect(mac.parts(on: board, as: other))

        let room = try await mac.rooms.open(RoomsModuleTests.spec, as: RoomsModuleTests.mira)
        let ticket = try #require(room.hosting?.pass?.ticket)
        try await eventually { await tablet.friendRooms().count == 1 }
        let listed: PotooInterface.FriendRoom = try #require(await tablet.friendRooms().first)
        #expect(listed.pass.room == room.id && listed.pass.ticket == ticket && listed.host.rawValue == mac.me.person.description)

        _ = await mac.rooms.friendRooms()
        try await eventually { await mac.rooms.statuses.count == 1 }
        #expect(await mac.rooms.friendRooms().isEmpty)

        let online = try await tablet.sit(.pass(listed.pass), as: SeatRequest(title: "0100000000010000", userSlot: .primary, account: "00000000000000a1", name: "iPad", compatibility: RoomsModuleTests.build))
        #expect(online.seat == 2)

        await mac.rooms.close(room.id)
        try await eventually { await tablet.friendRooms().isEmpty }
    }

    @Test func anInviteOnlyRoomIsListedOnMyOtherDevicesAndNotForFriends() async throws {
        let board = Switchboard()
        let mac = await Device(board, name: "Mira")
        let other = PeerDevice(person: mac.me.person, device: await Fresh.peer().device)
        let data = await MainActor.run { mac.burrow.burrow.data }
        try await data.register(DataKinds.all)
        let forFriends = Watched()
        let entries = data.entries(of: RoomsModule.roomStatus)
        let watcher = Task {
            for await list in entries { forFriends.set(list.map(\.value)) }
        }
        defer { watcher.cancel() }
        let tablet = RoomsModule(server: FakeRoomServer(), records: mac.records)
        await tablet.connect(mac.parts(on: board, as: other))

        var spec = RoomsModuleTests.spec
        spec.access = .inviteOnly
        let room = try await mac.rooms.open(spec, as: RoomsModuleTests.mira)
        try await eventually { await tablet.friendRooms().count == 1 }
        #expect(forFriends.first == nil)
        let renewed = try await mac.rooms.renewTicket(of: room.id)
        try await eventually { await tablet.friendRooms().first?.pass.ticket == renewed.ticket }

        try await mac.rooms.setAccess(.allFriends, of: room.id)
        try await eventually { forFriends.first?.room == room.id }
        #expect(await tablet.friendRooms().count == 1)
        try await mac.rooms.setAccess(.inviteOnly, of: room.id)
        try await eventually { forFriends.first == nil }

        let listed: PotooInterface.FriendRoom = try #require(await tablet.friendRooms().first)
        let online = try await tablet.sit(.pass(listed.pass), as: SeatRequest(title: "0100000000010000", userSlot: .primary, account: "00000000000000a1", name: "iPad", compatibility: RoomsModuleTests.build))
        #expect(online.seat == 2)

        await mac.rooms.close(room.id)
        try await eventually { await tablet.friendRooms().isEmpty }
    }
}

private final class Watched: Sendable {
    private let list = Mutex<[RoomStatus]>([])

    var first: RoomStatus? { list.withLock { $0.first } }

    func set(_ statuses: [RoomStatus]) {
        list.withLock { $0 = statuses }
    }
}
