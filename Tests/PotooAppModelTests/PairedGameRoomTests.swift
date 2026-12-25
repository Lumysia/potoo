import BurrowCore
import BurrowFake
import Foundation
@testable import PotooAppModel
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct PairedGameRoomTests {
    private static let mine = FakeSamples.lanternValley
    private static let theirs = FakeSamples.harborRacers

    private struct Pair {
        var player: FakeDevice
        var friend: FakeDevice
        var room: RoomState

        static func make(playerIDs: [String] = ["A", "B"], friendIDs: [String] = ["A", "B"], playerVersion: String = "4.0.0", friendVersion: String = "4.0.0") async throws -> Pair {
            let base = try await FakeScenario.standard()
            let friend = try await FakeDevice.make(world: base.world, person: FakeScenario.friend, deviceClass: .mac, cloud: FakeSaveCloud(account: "friend"), hosts: [base.host])
            try await friend.library.add(theirs, from: FakeScenario.hostPerson)
            try await friend.library.choose(PlayChoice(title: theirs.title, host: FakeScenario.hostPerson, base: theirs.base, update: theirs.versions.last?.update, chosen: Date()))
            try await friend.installer.prepare(theirs.title, on: nil)
            await friend.installer.waitUntilIdle(theirs.title)
            await base.device.engine.setSharedPlay(SharedPlay(ids: playerIDs, version: playerVersion), of: mine.title)
            await friend.engine.setSharedPlay(SharedPlay(ids: friendIDs, version: friendVersion), of: theirs.title)
            let spec = RoomSpec(title: theirs.title, gameName: theirs.name.resolved(), compatibility: try await friend.sessions.compatibility(of: theirs.title), capacity: 4)
            let room = try await friend.rooms.open(spec, as: try await friend.sessions.seat(for: theirs.title, in: .friends))
            _ = try await friend.sessions.start(LaunchRequest(title: theirs.title, room: room.id), decisions: FakeLaunchDecisions())
            return Pair(player: base.device, friend: friend, room: room)
        }
    }

    @Test func aRoomOfAGameThatPlaysWithMineIsListedOnMyGameAndJoinedWithIt() async throws {
        let pair = try await Pair.make()
        let services = TestWorld.services(on: pair.player)
        let detail = GameDetailModel(title: Self.mine.title, services: services)
        await detail.reload()
        let entry = try #require(detail.friendRooms.first)
        #expect(entry.isJoinable && entry.isForAnotherGame)
        #expect(entry.room.pass.title == Self.theirs.title)

        let play = PlayModel(services: services)
        #expect(await play.join(entry.room.pass) == nil)
        #expect(play.panel?.title == Self.mine.title && play.panel?.opening == .room(pair.room.id))
        await play.start(in: pair.room.id)
        let session = try #require(await services.sessions.current())
        #expect(session.title == Self.mine.title && session.room == pair.room.id)
        #expect(await pair.friend.rooms.state(of: pair.room.id)?.seats.seats.count == 2)
    }

    @Test func aGameThatSharesNoIdIsNeitherListedNorJoined() async throws {
        let pair = try await Pair.make(playerIDs: ["A"], friendIDs: ["B"])
        let services = TestWorld.services(on: pair.player)
        let detail = GameDetailModel(title: Self.mine.title, services: services)
        await detail.reload()
        #expect(detail.friendRooms.isEmpty)
        let room = try #require(await services.rooms.friendRooms().first)
        #expect(await PlayModel(services: services).join(room.pass)?.code == Reason.notInstalled.code)
    }

    @Test func aPairedGameAtAnotherVersionIsListedAndSaysWhyItCannotBeJoined() async throws {
        let pair = try await Pair.make(friendVersion: "3.0.1")
        let services = TestWorld.services(on: pair.player)
        let detail = GameDetailModel(title: Self.mine.title, services: services)
        await detail.reload()
        let entry = try #require(detail.friendRooms.first)
        #expect(entry.mismatch == .gameVersion && !entry.isJoinable)
        #expect(await PlayModel(services: services).join(entry.room.pass)?.code == Reason.buildMismatch.code)
    }

    @Test func publicRoomsOfAPairedGameAreListed() async throws {
        let pair = try await Pair.make()
        await pair.friend.rooms.close(pair.room.id)
        let theirs = try await pair.friend.sessions.compatibility(of: Self.theirs.title)
        let spec = RoomSpec(title: Self.theirs.title, gameName: Self.theirs.name.resolved(), compatibility: theirs, capacity: 4)
        _ = try await pair.friend.rooms.openPublic(spec, as: try await pair.friend.sessions.seat(for: Self.theirs.title, in: .public), consented: true)
        let mine = try await pair.player.sessions.compatibility(of: Self.mine.title)
        #expect(await pair.player.rooms.publicRooms(title: Self.mine.title, compatibility: mine).map(\.details.title) == [Self.theirs.title])
    }

    @Test func activityOffersTheRoomOfAPairedGameAndCallsNobodyPlayingBeforeTheGameIsUp() async throws {
        let pair = try await Pair.make()
        let fake = FakeBurrow(.fresh("Player"))
        let app = AppModel(services: TestWorld.services(on: pair.player, burrow: .ready(fake.burrow)))
        let juno = fake.requestFriendship(from: Profile(name: "Juno"))
        try await fake.burrow.friends.accept(juno)
        let person = try #require(fake.burrow.friends.directory.person(juno))
        let theirs = try await pair.friend.sessions.compatibility(of: Self.theirs.title)
        func now(_ phase: RoomStatus.Phase, hasGame: Bool) -> FriendsActivity.Now? {
            let pass = RoomPass(room: "room-1", ticket: Data([1]), title: Self.theirs.title, gameName: "Harbor Racers", compatibility: theirs)
            let room = PotooInterface.FriendRoom(host: PersonRef(juno), pass: pass, phase: phase, players: 1, capacity: 4, since: .now)
            return FriendsActivity.now(FriendRow(person: person, chat: nil, room: room, playing: nil, isFavorite: false)) { _ in hasGame }
        }
        let waiting = try #require(now(.waiting, hasGame: true))
        #expect(waiting.canJoin && !waiting.isPlaying)
        #expect(await app.services.game(joining: try #require(waiting.room).pass) == Self.mine.title)
        #expect(now(.waiting, hasGame: false)?.canJoin == false)
        #expect(now(.playing, hasGame: false)?.isPlaying == true)
    }
}
