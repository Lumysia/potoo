import BurrowCore
import BurrowFake
import PotooFakes
import PotooInterface
import Synchronization
import Testing
@testable import PotooRooms

@Suite(.timeLimit(.minutes(1))) struct RoomStatusTests {
    @Test func anAllFriendsRoomIsListedFromOpenThroughPlayToClose() async throws {
        let host = await Device(Switchboard(), name: "Mira")
        let seen = SeenStatuses()
        let data = await MainActor.run { host.burrow.burrow.data }
        try await data.register(DataKinds.all)
        let entries = data.entries(of: RoomsModule.roomStatus)
        let watcher = Task {
            for await list in entries { seen.set(list.map(\.value)) }
        }
        defer { watcher.cancel() }
        let current = { seen.first }

        let room = try await host.rooms.open(RoomsModuleTests.spec)
        try await eventually { current()?.room == room.id }
        #expect(current()?.phase == .waiting && current()?.capacity == 3 && current()?.title == RoomsModuleTests.spec.title)

        let online = try await host.rooms.enter(.hosting(room.id), as: SeatRequest(userSlot: .primary, account: "00000000000000a1", name: "Mira", compatibility: RoomsModuleTests.build))
        try await eventually { current()?.players == 1 }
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
}

final class SeenStatuses: Sendable {
    private let statuses = Mutex<[RoomStatus]>([])

    var first: RoomStatus? { statuses.withLock { $0.first } }

    func set(_ list: [RoomStatus]) {
        statuses.withLock { $0 = list }
    }
}
