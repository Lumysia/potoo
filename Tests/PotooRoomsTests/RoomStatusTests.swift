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

        let online = try await host.rooms.enter(.hosting(room.id), as: SeatRequest(userSlot: .primary, account: "00000000000000a1", name: "Mira", compatibility: RoomsModuleTests.build))
        let game = TestSession(online)
        try await host.rooms.attach(game, to: room.id)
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
        try await eventually { await tablet.friendRooms(title: nil).count == 1 }
        let listed: PotooInterface.FriendRoom = try #require(await tablet.friendRooms(title: nil).first)
        #expect(listed.pass.room == room.id && listed.pass.ticket == ticket && listed.host.rawValue == mac.me.person.description)
        #expect(await tablet.friendRooms(title: RoomsModuleTests.spec.title).count == 1)
        #expect(await tablet.friendRooms(title: "0100000000020000").isEmpty)

        _ = await mac.rooms.friendRooms(title: nil)
        try await eventually { await mac.rooms.statuses.count == 1 }
        #expect(await mac.rooms.friendRooms(title: nil).isEmpty)

        _ = try await mac.rooms.enter(.hosting(room.id), as: SeatRequest(userSlot: .primary, account: "00000000000000a1", name: "Mac", compatibility: RoomsModuleTests.build))
        let online = try await tablet.enter(.pass(listed.pass), as: SeatRequest(userSlot: .primary, account: "00000000000000a1", name: "iPad", compatibility: RoomsModuleTests.build))
        #expect(online.seat == 2)

        await mac.rooms.close(room.id)
        try await eventually { await tablet.friendRooms(title: nil).isEmpty }
    }
}

private final class Watched: Sendable {
    private let list = Mutex<[RoomStatus]>([])

    var first: RoomStatus? { list.withLock { $0.first } }

    func set(_ statuses: [RoomStatus]) {
        list.withLock { $0 = statuses }
    }
}
