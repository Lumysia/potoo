import BurrowCore
import BurrowFake
import Foundation
import GRDB
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing
@testable import PotooPlay

private let lantern = FakeSamples.lanternValley.title

private func module(on device: FakeDevice, database: DatabaseQueue) throws -> PlaySessionsModule {
    let player = Player(name: "Player 1", avatar: PlayerAvatar.next(after: []))
    return try PlaySessionsModule(database: database, device: device.info, parts: PlaySessionsModule.Parts(
        library: device.library, installer: device.installer, saves: device.saves, settings: device.settings,
        overlays: [device.workshop], engines: device.engines, rooms: device.rooms, players: FakePlayers([player]), player: player.id
    ))
}

private func record(_ session: String, on device: DeviceRef, from start: Date, minutes: Double) -> PlayRecord {
    PlayRecord(session: SessionID(session), title: lantern, device: device, gameBuild: "build", started: start, playable: start, ended: start.addingTimeInterval(minutes * 60), outcome: .exited)
}

@MainActor private func activity(of sessions: PlaySessionsModule) async throws -> Set<FriendActivity> {
    let burrow = FakeBurrow(.fresh("Mira"))
    try await burrow.burrow.data.register(DataKinds.all)
    await sessions.connect(burrow.burrow.data, as: PeerDevice(person: burrow.me, device: burrow.thisDevice), directory: burrow.burrow.friends.directory, events: burrow.burrow.events)
    return try await burrow.burrow.data.elements(in: GrowingSet<FriendActivity>(FriendActivity.self))
}

@Suite struct PlaySessionsModuleTests {
    @Test func aPlayerPlaysInTheirOwnSlotAndTheGameSeesEveryPlayer() async throws {
        let scenario = try await FakeScenario.standard()
        let device = scenario.device
        let first = Player(name: "Mira", avatar: PlayerAvatar(animal: "hare", color: "orange"))
        let players = FakePlayers([first])
        let second = try await players.add(name: "Ines", avatar: PlayerAvatar(animal: "cat", color: "teal"))
        let sessions = try PlaySessionsModule(database: try DatabaseQueue(), device: device.info, parts: PlaySessionsModule.Parts(
            library: device.library, installer: device.installer, saves: device.saves, settings: device.settings,
            overlays: [device.workshop], engines: device.engines, rooms: device.rooms, players: players, player: second.id, pictures: FakePlayerPictures()
        ))
        let id = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        let plan = try #require(await device.engine.session(id)).plan
        #expect(plan.userSlot == UserSlot(rawValue: 2))
        #expect(plan.users == [
            .primary: SessionUser(name: "Mira", picture: FakePlayerPictures.bytes(of: first.avatar, side: 256)),
            UserSlot(rawValue: 2)!: SessionUser(name: "Ines", picture: FakePlayerPictures.bytes(of: second.avatar, side: 256)),
        ])
        await device.engine.session(id)?.end(.exited)
        await sessions.waitUntilSettled(id)
    }

    @Test func aGameThatRefusedToLeaveItsSoundIsNotToldToAtTheNextStart() async throws {
        let device = try await FakeScenario.standard().device
        let sessions = try module(on: device, database: try DatabaseQueue())
        await device.engine.setLeavesSound(false)
        let first = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        #expect(await sessions.leaveSound(toCall: true) == false)
        await device.engine.session(first)?.end(.exited)
        await sessions.waitUntilSettled(first)
        await device.engine.setLeavesSound(true)
        let second = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        #expect(await device.engine.session(second)?.received.contains(.leaveSound(true)) == false)
        await device.engine.session(second)?.end(.exited)
        await sessions.waitUntilSettled(second)
    }

    @Test func everyPictureTheGameGetsWearsTheRingOfThisDevice() async throws {
        let scenario = try await FakeScenario.standard()
        let device = scenario.device
        let first = Player(name: "Mira", avatar: PlayerAvatar(animal: "hare", color: "orange"))
        let players = FakePlayers([first])
        let second = try await players.add(name: "Ines", avatar: PlayerAvatar(animal: "cat", color: "teal"))
        let sessions = try PlaySessionsModule(database: try DatabaseQueue(), device: device.info, parts: PlaySessionsModule.Parts(
            library: device.library, installer: device.installer, saves: device.saves, settings: device.settings,
            overlays: [device.workshop], engines: device.engines, rooms: device.rooms, players: players, player: second.id, pictures: FakePlayerPictures()
        ))
        await sessions.showRing { "mint" }
        let id = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        let plan = try #require(await device.engine.session(id)).plan
        let ring = Data(" ring mint".utf8)
        #expect(plan.users[.primary]?.picture == FakePlayerPictures.bytes(of: first.avatar, side: 256) + ring)
        #expect(plan.users[UserSlot(rawValue: 2)!]?.picture == FakePlayerPictures.bytes(of: second.avatar, side: 256) + ring)
        await device.engine.session(id)?.end(.exited)
        await sessions.waitUntilSettled(id)
    }

    @Test func theHostSitsInTheirRoomAsThePlayerTheyLaunchAs() async throws {
        let scenario = try await FakeScenario.standard()
        let device = scenario.device
        let players = FakePlayers([Player(name: "Mira", avatar: PlayerAvatar(animal: "hare", color: "orange"))])
        let mira = try #require(await players.all().first)
        let sessions = try PlaySessionsModule(database: try DatabaseQueue(), device: device.info, parts: PlaySessionsModule.Parts(
            library: device.library, installer: device.installer, saves: device.saves, settings: device.settings,
            overlays: [device.workshop], engines: device.engines, rooms: device.rooms, players: players, player: mira.id, pictures: FakePlayerPictures()
        ))
        await #expect(throws: Reason.noOnlineIdentity) { try await sessions.seat(for: lantern, in: .friends) }
        let burrow = await FakeBurrow(.fresh("Mira"))
        await sessions.connect(burrow.burrow.data, as: PeerDevice(person: burrow.me, device: burrow.thisDevice), directory: burrow.burrow.friends.directory, events: burrow.burrow.events)
        await #expect(throws: Reason.notInstalled) { try await sessions.seat(for: "0100000000990000", in: .friends) }
        let seat = try await sessions.seat(for: lantern, in: .friends)
        let build = try #require(await device.installer.state(of: lantern).current)
        let room = try await device.rooms.open(RoomSpec(title: lantern, gameName: "Lantern Valley", compatibility: build.compatibility(gameplayMods: nil, sharedPlay: nil), capacity: 4, access: .allFriends), as: seat)
        #expect(room.seats.seat(1)?.name == "Mira")
        let id = try await sessions.start(LaunchRequest(title: lantern, room: room.id), decisions: FakeLaunchDecisions())
        let plan = try #require(await device.engine.session(id)).plan
        #expect(plan.online?.mine == room.seats.seat(1), "the game plays from the seat the room opened with")
        let public1 = try await sessions.seat(for: lantern, in: .public), public2 = try await sessions.seat(for: lantern, in: .public)
        #expect(Set([seat.account, public1.account, public2.account]).count == 3, "every public room has an account of its own")
        await device.engine.session(id)?.end(.exited)
        await sessions.waitUntilSettled(id)
    }

    @Test func aSessionInAFriendRoomRemembersWhoElseTookASeat() async throws {
        let scenario = try await FakeScenario.standard()
        let device = scenario.device
        let friend = try await FakeDevice.make(world: scenario.world, person: FakeScenario.friend, deviceClass: .mac, cloud: FakeSaveCloud(), hosts: [scenario.host])
        try await friend.install(FakeSamples.lanternValley, like: device)
        let sessions = try module(on: device, database: try DatabaseQueue())
        let build = try #require(await device.installer.state(of: lantern).current)
        let room = try await device.rooms.open(RoomSpec(title: lantern, gameName: "Lantern Valley", compatibility: build.compatibility(gameplayMods: nil, sharedPlay: nil), capacity: 4, access: .allFriends), as: try await device.sessions.seat(for: lantern, in: .friends))
        let id = try await sessions.start(LaunchRequest(title: lantern, room: room.id), decisions: FakeLaunchDecisions())
        let engine = try #require(await device.engine.session(id))
        await engine.becomePlayable()
        let pass = try #require(await device.rooms.state(of: room.id)?.hosting?.pass)
        _ = try await friend.rooms.enter(.pass(pass), as: SeatRequest(title: lantern, userSlot: .primary, account: "account-guest", name: "Guest", compatibility: pass.compatibility))
        let theirs = try await friend.sessions.start(LaunchRequest(title: lantern, room: room.id), decisions: FakeLaunchDecisions())
        try await eventually { await device.rooms.state(of: room.id)?.playing == [1, 2] }
        await engine.end(.exited)
        await sessions.waitUntilSettled(id)
        #expect(try await sessions.records(of: lantern).first?.playedWith == [FakeScenario.friend])

        await friend.engine.session(theirs)?.end(.exited)
        await friend.sessions.waitUntilSettled(theirs)
        let waited = try await sessions.start(LaunchRequest(title: lantern, room: room.id), decisions: FakeLaunchDecisions())
        #expect(await device.rooms.state(of: room.id)?.seats.seats.count == 2)
        await device.engine.session(waited)?.end(.exited)
        await sessions.waitUntilSettled(waited)
        #expect(try await sessions.records(of: lantern).first { $0.session == waited }?.playedWith == nil, "someone who only sat in the room didn't play")

        let alone = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        await device.engine.session(alone)?.end(.exited)
        await sessions.waitUntilSettled(alone)
        #expect(try await sessions.records(of: lantern).first { $0.session == alone }?.playedWith == nil)
        await device.rooms.close(room.id)
    }

    @Test(arguments: [true, false])
    func aGameThatCantReachItsRoomIsStoppedAndLeavesThePlayerInIt(real: Bool) async throws {
        let scenario = try await FakeScenario.standard()
        let device = scenario.device
        let sessions: any PlaySessions = real ? try module(on: device, database: try DatabaseQueue()) : device.sessions
        let build = try #require(await device.installer.state(of: lantern).current)
        let room = try await device.rooms.open(RoomSpec(title: lantern, gameName: "Lantern Valley", compatibility: build.compatibility(gameplayMods: nil, sharedPlay: nil), capacity: 4, access: .allFriends), as: try await device.sessions.seat(for: lantern, in: .friends))
        await device.engine.failNextNetwork()
        await #expect(throws: Reason.unsupported) { try await sessions.start(LaunchRequest(title: lantern, room: room.id), decisions: FakeLaunchDecisions()) }
        #expect(await device.engine.runningSessions().isEmpty)
        #expect(await sessions.current() == nil)
        #expect(await device.rooms.hosted()?.id == room.id, "the player still sits in the room")
        try await eventually { await device.rooms.state(of: room.id)?.playing == [] }
        let next = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        #expect(await sessions.current()?.id == next)
        await sessions.stop()
    }

    @Test(arguments: [true, false])
    func aGuestWhoStopsAtASaveQuestionStaysInTheRoomAndCanStartLater(real: Bool) async throws {
        let scenario = try await FakeScenario.standard()
        let guest = scenario.device
        let host = try await FakeDevice.make(world: scenario.world, person: FakeScenario.friend, deviceClass: .mac, cloud: FakeSaveCloud(), hosts: [scenario.host])
        try await host.install(FakeSamples.lanternValley, like: guest)
        let compatibility = try await host.sessions.compatibility(of: lantern)
        let room = try await host.rooms.open(RoomSpec(title: lantern, gameName: "Lantern Valley", compatibility: compatibility, capacity: 4), as: try await host.sessions.seat(for: lantern, in: .friends))
        _ = try await guest.rooms.enter(.pass(try #require(room.hosting?.pass)), as: try await guest.sessions.seat(for: lantern, in: .friends))
        let sessions: any PlaySessions = real ? try module(on: guest, database: try DatabaseQueue()) : guest.sessions

        await scenario.cloud.setStatus(.unavailable(.offline))
        await #expect(throws: Reason.cancelled) {
            try await sessions.start(LaunchRequest(title: lantern, room: room.id), decisions: FakeLaunchDecisions(saveChoice: nil))
        }
        #expect(await sessions.current() == nil)
        #expect(await guest.rooms.state(of: room.id)?.isSeated == true)
        #expect(await host.rooms.state(of: room.id)?.seats.seats.count == 2)

        let id = try await sessions.start(LaunchRequest(title: lantern, room: room.id), decisions: FakeLaunchDecisions(saveChoice: .offline))
        #expect(await guest.engine.session(id)?.plan.online?.seat == 2)
        await sessions.stop()
        await host.rooms.close(room.id)
    }

    @Test func aPlayerWithAPhotoShowsItToTheGameAndOneWhosePhotoIsMissingShowsTheirAnimal() async throws {
        let scenario = try await FakeScenario.standard()
        let device = scenario.device
        let photos = FakePlayerPhotos()
        let jpeg = Data("a small square".utf8)
        let kept = PlayerPhoto(digest: "kept", size: jpeg.count)
        try photos.keep(jpeg, as: kept)
        let first = Player(name: "Mira", avatar: PlayerAvatar(animal: "hare", color: "orange", photo: kept))
        let players = FakePlayers([first])
        let second = try await players.add(name: "Ines", avatar: PlayerAvatar(animal: "cat", color: "teal", photo: PlayerPhoto(digest: "missing", size: 3)))
        let sessions = try PlaySessionsModule(database: try DatabaseQueue(), device: device.info, parts: PlaySessionsModule.Parts(
            library: device.library, installer: device.installer, saves: device.saves, settings: device.settings,
            overlays: [device.workshop], engines: device.engines, rooms: device.rooms, players: players, player: first.id, pictures: FakePlayerPictures(), photos: photos
        ))
        let id = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        let plan = try #require(await device.engine.session(id)).plan
        #expect(plan.users[.primary]?.picture == jpeg)
        #expect(plan.users[UserSlot(rawValue: 2)!]?.picture == FakePlayerPictures.bytes(of: second.avatar, side: 256))
        await device.engine.session(id)?.end(.exited)
        await sessions.waitUntilSettled(id)
    }

    @Test func aSessionIsRecordedOnceWithItsLastSave() async throws {
        let scenario = try await FakeScenario.standard()
        let sessions = try module(on: scenario.device, database: try DatabaseQueue())
        let id = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        #expect(await sessions.current()?.id == id)
        let engine = try #require(await scenario.device.engine.session(id))
        await engine.becomePlayable()
        let commit = try #require(await engine.commitSave(Data("second harvest".utf8)))
        await engine.end(.exited)
        await sessions.waitUntilSettled(id)

        let records = try await sessions.records(of: lantern)
        #expect(records.map(\.session) == [id])
        #expect(records.first?.lastSave?.number == commit.number)
        #expect(records.first?.lastSave?.digest == commit.digest)
        #expect(records.first?.outcome == .exited)
        #expect(await sessions.current() == nil)
        #expect(try await scenario.device.saves.snapshots(of: lantern, part: .player(.primary)).contains { $0.digest == commit.digest })
    }

    @Test func cheatsThatCantBeReadAreLeftOutOnlyWhenThePlayerSaysSo() async throws {
        let scenario = try await FakeScenario.standard()
        let device = scenario.device
        let cheats = FakeCheatLibrary()
        let unreadable = Reason.cheatsUnreadable.with(["cause": "offline"])
        await cheats.setUnreadable(unreadable)
        let sessions = try PlaySessionsModule(database: try DatabaseQueue(), device: device.info, parts: PlaySessionsModule.Parts(
            library: device.library, installer: device.installer, saves: device.saves, settings: device.settings,
            overlays: [cheats, FakeAmiiboLibrary()], engines: device.engines, rooms: device.rooms
        ))
        await #expect(throws: Reason.cancelled) {
            try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions(proceeds: false))
        }
        let id = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        #expect(await device.engine.session(id)?.plan.overlays.map(\.role) == [.amiibo])
    }

    @Test func anEngineIsHandedOnlyTheOverlaysItCanLay() async throws {
        let device = try await FakeScenario.standard().device
        await device.engine.setCapabilities([.amiibo])
        let cheats = FakeCheatLibrary()
        await cheats.setUnreadable(Reason.cheatsUnreadable.with(["cause": "offline"]))
        let sessions = try PlaySessionsModule(database: try DatabaseQueue(), device: device.info, parts: PlaySessionsModule.Parts(
            library: device.library, installer: device.installer, saves: device.saves, settings: device.settings,
            overlays: [cheats, FakeAmiiboLibrary()], engines: device.engines, rooms: device.rooms
        ))
        let id = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions(proceeds: false))
        #expect(await device.engine.session(id)?.plan.overlays.map(\.role) == [.amiibo])
    }

    @Test func aSessionWhoseRecordCantBeKeptStillEndsAndIsRecordedLater() async throws {
        let scenario = try await FakeScenario.standard()
        let database = try DatabaseQueue()
        let sessions = try module(on: scenario.device, database: database)
        var changes = sessions.changes().makeAsyncIterator()
        let id = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        let engine = try #require(await scenario.device.engine.session(id))
        await engine.becomePlayable()
        try await database.write { db in try db.execute(sql: "CREATE TRIGGER full BEFORE INSERT ON play_record BEGIN SELECT RAISE(ABORT, 'full'); END") }
        await engine.end(.exited)
        await sessions.waitUntilSettled(id)
        var ended: PlayRecord?
        while ended == nil, let change = await changes.next() {
            if case .ended(let record) = change { ended = record }
        }
        #expect(ended?.session == id)
        #expect(await sessions.current() == nil)
        #expect(try await sessions.records(of: lantern).isEmpty)

        try await database.write { db in try db.execute(sql: "DROP TRIGGER full") }
        await sessions.settleUnfinished()
        #expect(try await sessions.records(of: lantern).map(\.session) == [id])
    }

    @Test func recordsThatCantBeReadAreAnErrorAndNotNoPlayTime() async throws {
        let scenario = try await FakeScenario.standard()
        let database = try DatabaseQueue()
        let sessions = try module(on: scenario.device, database: database)
        try await database.write { db in try db.execute(sql: "ALTER TABLE play_record RENAME TO moved") }
        await #expect(throws: Reason.self) { try await sessions.records(of: nil) }
        await #expect(throws: Reason.self) { try await sessions.playTime(of: lantern) }
    }

    @Test func aKilledSessionIsSettledOnceAfterARestart() async throws {
        let scenario = try await FakeScenario.standard()
        let database = try DatabaseQueue()
        let first = try module(on: scenario.device, database: database)
        let id = try await first.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        let engine = try #require(await scenario.device.engine.session(id))
        await engine.becomePlayable()
        await engine.kill()
        await first.waitUntilSettled(id)
        #expect(try await first.records(of: lantern).isEmpty)

        let restarted = try module(on: scenario.device, database: database)
        await restarted.settleUnfinished()
        await restarted.settleUnfinished()
        let records = try await restarted.records(of: lantern)
        #expect(records.map(\.session) == [id])
        #expect(records.first?.outcome == .killed)
        #expect(await scenario.device.engine.unsettledSessions().isEmpty)
        #expect(try await activity(of: restarted).map(\.title) == [lantern])
    }

    @Test func aLaunchThatFailsBeforeItsFirstFrameCountsNoTime() async throws {
        let scenario = try await FakeScenario.standard()
        let sessions = try module(on: scenario.device, database: try DatabaseQueue())
        await scenario.device.engine.failNextLaunch(.launchFailed)
        let id = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        await sessions.waitUntilSettled(id)
        #expect(await sessions.current() == nil)
        #expect(try await sessions.records(of: lantern).map(\.outcome) == [.launchFailed(.launchFailed)])
        #expect(try await sessions.playTime(of: lantern) == .zero)
        _ = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
    }

    @Test func quittingBeforeTheFirstFrameDoesNotRollAnUpdateBack() async throws {
        let scenario = try await FakeScenario.standard()
        let device = scenario.device
        let sessions = try module(on: device, database: try DatabaseQueue())
        let proven = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        await device.engine.session(proven)?.end(.exited)
        await sessions.waitUntilSettled(proven)

        let game = FakeSamples.lanternValley
        let first = await device.installer.state(of: lantern).current?.request
        try await device.library.choose(PlayChoice(title: game.title, host: FakeScenario.hostPerson, base: game.base, update: game.versions.first?.update, chosen: Date()))
        try await device.installer.prepare(lantern, on: nil)
        try await eventually {
            let updated = await device.installer.state(of: lantern)
            return updated.current?.request != first && updated.fallback != nil
        }
        let updated = await device.installer.state(of: lantern)
        #expect(updated.awaitingFirstLaunch)

        await device.engine.setStartsPlayable(false)
        let quit = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        await device.engine.session(quit)?.end(.exited)
        await sessions.waitUntilSettled(quit)
        let after = await device.installer.state(of: lantern)
        #expect(after.current?.request == updated.current?.request)
        #expect(after.awaitingFirstLaunch)

        let failed = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        await device.engine.session(failed)?.end(.crashed(nil))
        await sessions.waitUntilSettled(failed)
        #expect(await device.installer.state(of: lantern).current?.request == updated.fallback?.request)
    }

    @Test func aGameStillRunningAfterTheAppRestartedIsFollowedAndSettledOnce() async throws {
        let scenario = try await FakeScenario.standard()
        let before = try module(on: scenario.device, database: try DatabaseQueue())
        let id = try await before.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        let engine = try #require(await scenario.device.engine.session(id))
        await engine.becomePlayable()
        let commit = try #require(await engine.commitSave(Data("while the app was gone".utf8)))

        let restarted = try module(on: scenario.device, database: try DatabaseQueue())
        await restarted.settleUnfinished()
        #expect(await restarted.current()?.id == id)
        #expect(try await restarted.records(of: lantern).isEmpty)
        await engine.end(.exited)
        await restarted.waitUntilSettled(id)
        let records = try await restarted.records(of: lantern)
        #expect(records.map(\.session) == [id])
        #expect(records.first?.lastSave?.digest == commit.digest)
        #expect(await restarted.current() == nil)
    }

    @Test func oneSessionAtATime() async throws {
        let scenario = try await FakeScenario.standard()
        let sessions = try module(on: scenario.device, database: try DatabaseQueue())
        _ = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        await #expect(throws: Reason.busy) {
            try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        }
    }
}

@MainActor @Suite struct FriendsInTheGame {
    @Test func theGameListsTheIdentitysFriendsAndFollowsThem() async throws {
        let scenario = try await FakeScenario.standard()
        let sessions = try module(on: scenario.device, database: try DatabaseQueue())
        let burrow = FakeBurrow(.fresh("Mira"))
        try await burrow.burrow.data.register(DataKinds.all)
        let ines = burrow.requestFriendship(from: Profile(name: "Ines"))
        try await burrow.burrow.friends.accept(ines)
        await sessions.connect(burrow.burrow.data, as: PeerDevice(person: burrow.me, device: burrow.thisDevice), directory: burrow.burrow.friends.directory, events: burrow.burrow.events)

        let id = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        let engine = try #require(await scenario.device.engine.session(id))
        let friend = PersonRef(ines)
        #expect(engine.plan.friends == [SessionFriend(person: friend, name: "Ines", online: false)])

        try burrow.setPresence(.online(nil), of: ines)
        let online = EngineCommand.friends([SessionFriend(person: friend, name: "Ines", online: true)])
        try await eventually { await engine.received.contains(online) }
        await engine.end(.exited)
        await sessions.waitUntilSettled(id)
    }

    @Test func aGameFoundAfterARestartIsSentNoFriendsSinceItsRoomIsUnknown() async throws {
        let device = try await FakeScenario.standard().device
        let id = try await module(on: device, database: try DatabaseQueue()).start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        let engine = try #require(await device.engine.session(id))
        let restarted = try module(on: device, database: try DatabaseQueue())
        await restarted.settleUnfinished()
        #expect(await restarted.current()?.id == id)
        let burrow = FakeBurrow(.fresh("Mira"))
        try await burrow.burrow.data.register(DataKinds.all)
        let ines = burrow.requestFriendship(from: Profile(name: "Ines"))
        try await burrow.burrow.friends.accept(ines)
        await restarted.connect(burrow.burrow.data, as: PeerDevice(person: burrow.me, device: burrow.thisDevice), directory: burrow.burrow.friends.directory, events: burrow.burrow.events)
        try burrow.setPresence(.online(nil), of: ines)
        try await Task.sleep(for: .milliseconds(200))
        #expect(await engine.received.isEmpty)
        await engine.end(.exited)
        await restarted.waitUntilSettled(id)
    }

    @Test(arguments: [RoomState.Kind.friends, .public]) func onlyAFriendRoomsGameListsFriends(kind: RoomState.Kind) async throws {
        let device = try await FakeScenario.standard().device
        let sessions = try module(on: device, database: try DatabaseQueue())
        let burrow = FakeBurrow(.fresh("Mira"))
        try await burrow.burrow.data.register(DataKinds.all)
        let ines = burrow.requestFriendship(from: Profile(name: "Ines"))
        try await burrow.burrow.friends.accept(ines)
        await sessions.connect(burrow.burrow.data, as: PeerDevice(person: burrow.me, device: burrow.thisDevice), directory: burrow.burrow.friends.directory, events: burrow.burrow.events)
        let spec = RoomSpec(title: lantern, gameName: "Lantern Valley", compatibility: try await sessions.compatibility(of: lantern), capacity: 4)
        let seat = try await sessions.seat(for: lantern, in: kind)
        let room = kind == .public ? try await device.rooms.openPublic(spec, as: seat, consented: true) : try await device.rooms.open(spec, as: seat)

        let id = try await sessions.start(LaunchRequest(title: lantern, room: room.id), decisions: FakeLaunchDecisions())
        let engine = try #require(await device.engine.session(id))
        #expect(engine.plan.friends.isEmpty == (kind == .public))
        try burrow.setPresence(.online(nil), of: ines)
        let update = EngineCommand.friends([SessionFriend(person: PersonRef(ines), name: "Ines", online: true)])
        if kind == .friends {
            try await eventually { await engine.received.contains(update) }
        } else {
            try await Task.sleep(for: .milliseconds(200))
            #expect(await !engine.received.contains(update))
        }
        await engine.end(.exited)
        await sessions.waitUntilSettled(id)
    }

    @Test func aLocalPlayerHasNoFriendList() async throws {
        let scenario = try await FakeScenario.standard()
        let sessions = try module(on: scenario.device, database: try DatabaseQueue())
        let id = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        let engine = try #require(await scenario.device.engine.session(id))
        #expect(engine.plan.friends.isEmpty)
        await engine.end(.exited)
        await sessions.waitUntilSettled(id)
    }
}

@MainActor @Suite struct PlayTimeAcrossDevices {
    @Test func overlappingTimeOnTwoDevicesCountsOnce() async throws {
        let scenario = try await FakeScenario.standard()
        let sessions = try module(on: scenario.device, database: try DatabaseQueue())
        let burrow = FakeBurrow(.fresh("Mira"))
        try await burrow.burrow.data.register(DataKinds.all)
        await sessions.connect(burrow.burrow.data, as: PeerDevice(person: burrow.me, device: burrow.thisDevice), directory: burrow.burrow.friends.directory, events: burrow.burrow.events)

        let noon = Date(timeIntervalSince1970: 1_800_000_000)
        let kind = GrowingSet<PlayRecord>(PlayRecord.self)
        try await burrow.burrow.data.insert(record("phone", on: "phone", from: noon, minutes: 60), into: kind)
        try await burrow.burrow.data.insert(record("mac", on: "mac", from: noon.addingTimeInterval(30 * 60), minutes: 60), into: kind)
        try await burrow.burrow.data.insert(record("ipad", on: "ipad", from: noon.addingTimeInterval(3 * 3600), minutes: 15), into: kind)

        try await eventually { try await sessions.playTime(of: lantern) == .seconds(105 * 60) }
        #expect(try await sessions.records(of: lantern).map(\.session) == ["ipad", "mac", "phone"])
    }

    @Test func thisDevicesSessionsReachBurrow() async throws {
        let scenario = try await FakeScenario.standard()
        let sessions = try module(on: scenario.device, database: try DatabaseQueue())
        let id = try await sessions.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        let engine = try #require(await scenario.device.engine.session(id))
        await engine.becomePlayable()
        await engine.end(.exited)
        await sessions.waitUntilSettled(id)

        let burrow = FakeBurrow(.fresh("Mira"))
        try await burrow.burrow.data.register(DataKinds.all)
        await sessions.connect(burrow.burrow.data, as: PeerDevice(person: burrow.me, device: burrow.thisDevice), directory: burrow.burrow.friends.directory, events: burrow.burrow.events)
        let synced = try await burrow.burrow.data.elements(in: GrowingSet<PlayRecord>(PlayRecord.self))
        #expect(synced.map(\.session) == [id])
        let activity = try await burrow.burrow.data.elements(in: GrowingSet<FriendActivity>(FriendActivity.self))
        #expect(activity.map(\.kind) == [.startedPlaying])
    }

    @Test func importedHistoryIsStoredOnceAndSyncedWithoutFriendActivity() async throws {
        let scenario = try await FakeScenario.standard()
        let sessions = try module(on: scenario.device, database: try DatabaseQueue())
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let old = [record("old/1", on: scenario.device.info.id, from: start, minutes: 30), record("old/2", on: scenario.device.info.id, from: start.addingTimeInterval(7200), minutes: 15)]
        #expect(try await sessions.importRecords(old) == 2)
        #expect(try await sessions.importRecords(old) == 0)
        #expect(try await sessions.playTime(of: lantern) == .seconds(45 * 60))

        let burrow = FakeBurrow(.fresh("Mira"))
        try await burrow.burrow.data.register(DataKinds.all)
        await sessions.connect(burrow.burrow.data, as: PeerDevice(person: burrow.me, device: burrow.thisDevice), directory: burrow.burrow.friends.directory, events: burrow.burrow.events)
        let synced = try await burrow.burrow.data.elements(in: GrowingSet<PlayRecord>(PlayRecord.self))
        #expect(Set(synced.map(\.session)) == ["old/1", "old/2"])
        #expect(try await burrow.burrow.data.elements(in: GrowingSet<FriendActivity>(FriendActivity.self)).isEmpty)
    }
}

@MainActor @Suite struct PlayingStatusTests {
    @Test func theSameGameOnAnotherDeviceAsksBeforeStarting() async throws {
        let scenario = try await FakeScenario.standard()
        let burrow = FakeBurrow(.fresh("Mira"))
        try await burrow.burrow.data.register(DataKinds.all)
        let phone = try module(on: scenario.device, database: try DatabaseQueue())
        await phone.connect(burrow.burrow.data, as: PeerDevice(person: burrow.me, device: burrow.thisDevice), directory: burrow.burrow.friends.directory, events: burrow.burrow.events)
        let tablet = try module(on: scenario.device, database: try DatabaseQueue())
        await tablet.connect(burrow.burrow.data, as: PeerDevice(person: burrow.me, device: try #require(DeviceID(burrow.me.description))), directory: burrow.burrow.friends.directory, events: burrow.burrow.events)

        let id = try await phone.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions())
        await scenario.device.engine.session(id)?.becomePlayable()
        try await eventually { await tablet.presence.playingElsewhere(lantern) }
        await #expect(throws: Reason.cancelled) {
            try await tablet.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions(proceeds: false))
        }

        await scenario.device.engine.session(id)?.end(.exited)
        await phone.waitUntilSettled(id)
        try await eventually { await !tablet.presence.playingElsewhere(lantern) }
        let left = try await tablet.start(LaunchRequest(title: lantern), decisions: FakeLaunchDecisions(proceeds: false))
        #expect(await tablet.current()?.id == left)
    }
}
