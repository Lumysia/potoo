import BurrowCore
import BurrowFake
import Foundation
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Synchronization
import Testing
@testable import PotooAppModel

@Suite(.timeLimit(.minutes(1)))
struct PlayersModelTests {
    static let ines = Player(id: "ines", name: "Ines", avatar: PlayerAvatar(animal: "cat", color: "blue"), added: Date(timeIntervalSince1970: 1))
    static let noor = Player(id: "noor", name: "Noor", avatar: PlayerAvatar(animal: "hare", color: "green"), person: FakeScenario.player, slot: UserSlot(rawValue: 2)!, added: Date(timeIntervalSince1970: 2))

    @Test func opensThePlayerWhoPlayedLast() async throws {
        let stacks = TestStacks(players: [Self.ines, Self.noor])
        try await stacks.players.activate(Self.noor.id)
        let model = PlayersModel(stacks: stacks)
        await model.start()
        #expect(model.active?.id == Self.noor.id)
        #expect(model.players.map(\.id) == [Self.ines.id, Self.noor.id])
        #expect(await stacks.openCount == 1)
    }

    @Test func asksWhoPlaysWhenTheDeviceIsSetTo() async throws {
        let stacks = TestStacks(players: [Self.ines, Self.noor])
        try await stacks.players.setAsksAtLaunch(true)
        let model = PlayersModel(stacks: stacks)
        await model.start()
        guard case .choosing = model.phase else {
            Issue.record("expected the question, got \(model.phase)")
            return
        }
        #expect(await stacks.openCount == 0)
        await model.play(as: Self.noor.id)
        #expect(model.active?.id == Self.noor.id)
    }

    @Test func whoeverIsOpenRunsWithoutAWindowAndCallsForNobodyAreTurnedAway() async throws {
        let stacks = TestStacks(players: [Self.ines, Self.noor])
        try await stacks.players.setAsksAtLaunch(true)
        let model = PlayersModel(stacks: stacks)
        let calls = FakeSystemCalls()
        var served: [PlayerID] = []
        let running = Task { await model.run(calls: calls) { served.append($0.services.player) } }
        defer { running.cancel() }
        await model.start()
        let call = SystemCall(id: UUID(), name: "Wren", link: AppRoute.game(FakeSamples.lanternValley.title).url, player: Self.ines.id, until: .now + 60)
        await calls.report(call)
        try await eventually { await calls.ended[call.id] == .failed }
        await model.play(as: Self.noor.id)
        try await eventually { served == [Self.noor.id] }
        await model.play(as: Self.ines.id)
        try await eventually { served == [Self.noor.id, Self.ines.id] }
    }

    @Test func aLinkThatArrivesBeforeAPlayerIsChosenOpensAfterwards() async throws {
        let stacks = TestStacks(players: [Self.ines, Self.noor])
        try await stacks.players.setAsksAtLaunch(true)
        let model = PlayersModel(stacks: stacks)
        model.open(AppRoute.game(FakeSamples.lanternValley.title).url)
        await model.start()
        model.open(AppRoute.play(FakeSamples.lanternValley.title).url)
        await model.play(as: Self.ines.id)
        #expect(model.app?.paths[.library] == [.game(FakeSamples.lanternValley.title)])
        #expect(model.app?.confirming == .linked(.play(FakeSamples.lanternValley.title)))
        await model.play(as: Self.noor.id)
        #expect(model.app?.confirming == nil, "a link opens once")
    }

    @Test func switchingClosesOnePlayerAndOpensTheOtherKeepingTheSection() async throws {
        let stacks = TestStacks(players: [Self.ines, Self.noor])
        let model = PlayersModel(stacks: stacks)
        await model.start()
        model.app?.section = .activity
        await model.play(as: Self.noor.id)
        #expect(model.active?.id == Self.noor.id)
        #expect(model.app?.identity.isOnline == true)
        #expect(model.app?.section == .activity)
        #expect(await stacks.closeCount == 1)
        #expect(await stacks.closesKeepingDownloads == 1)
        #expect(await stacks.restCount == 0)
        #expect(try await stacks.players.active().id == Self.noor.id)
    }

    @Test func aPlayerWhoCantBeOpenedIsNotTheOneWhoPlayedLastAndOthersStillPlay() async throws {
        let broken = Mutex(true), noor = Self.noor.id
        let stacks = TestStacks(players: [Self.ines, Self.noor]) { player throws(Reason) in
            if player.id == noor, broken.withLock({ $0 }) { throw .unreadableData }
            return await TestWorld.services(on: try await FakeScenario.standard().device, player: player)
        }
        let model = PlayersModel(stacks: stacks)
        await model.start()
        await model.play(as: noor)
        guard case .failed(.unreadableData) = model.phase else {
            Issue.record("expected the failure, got \(model.phase)")
            return
        }
        #expect(try await stacks.players.active().id == Self.ines.id)
        model.chooseAfterFailure()
        await model.play(as: Self.ines.id)
        #expect(model.active?.id == Self.ines.id)
        await model.play(as: noor)
        broken.withLock { $0 = false }
        await model.openAgain()
        #expect(model.active?.id == noor)
        #expect(try await stacks.players.active().id == noor)
    }

    @Test func aRunningGameKeepsThePlayer() async throws {
        let stacks = TestStacks(players: [Self.noor, Self.ines])
        let model = PlayersModel(stacks: stacks)
        await model.start()
        let device = try #require(await stacks.device(of: Self.noor.id))
        _ = try await device.sessions.start(LaunchRequest(title: FakeSamples.lanternValley.title), decisions: FakeLaunchDecisions())
        #expect(await model.switchBlocker() == .gameRunning)
        await model.play(as: Self.ines.id)
        #expect(model.failure == .gameRunning)
        #expect(model.active?.id == Self.noor.id)
        #expect(await stacks.closeCount == 0)
    }

    @Test func removingAPlayerErasesThemAndTheLastOneStays() async throws {
        let stacks = TestStacks(players: [Self.ines, Self.noor])
        let model = PlayersModel(stacks: stacks)
        await model.start()
        await model.remove(Self.ines.id, for: "test")
        #expect(model.players.map(\.id) == [Self.noor.id])
        #expect(model.active?.id == Self.noor.id)
        #expect(await stacks.erased == [Self.ines.id])
        #expect(await stacks.erasedSaves == [.primary])
        #expect(await stacks.forgotten.isEmpty)
        await model.remove(Self.noor.id, for: "test")
        #expect(model.failure == .lastPlayer)
        #expect(model.players.count == 1)
    }

    @Test func removingAnOnlinePlayerWhoIsNotPlayingLeavesTheOneWhoIs() async throws {
        let stacks = TestStacks(players: [Self.ines, Self.noor])
        await stacks.setForgetting(.success(false), of: Self.noor.id)
        let model = PlayersModel(stacks: stacks)
        await model.start()
        let opened = await stacks.openCount
        await model.remove(Self.noor.id, for: "test")
        #expect(await stacks.openCount == opened)
        #expect(model.active?.id == Self.ines.id)
        #expect(await stacks.forgotten == [Self.noor.id])
        #expect(await stacks.erasedSaves == [Self.noor.slot])
        #expect(await stacks.erased == [Self.noor.id])
        #expect(model.players.map(\.id) == [Self.ines.id])
        #expect(model.failure == .stillListed)
    }

    @Test func aPlayerWhoseIdentityCantBeForgottenKeepsEverything() async throws {
        let stacks = TestStacks(players: [Self.ines, Self.noor])
        await stacks.setForgetting(.failure(.keeperHasDevices), of: Self.noor.id)
        let model = PlayersModel(stacks: stacks)
        await model.start()
        await model.remove(Self.noor.id, for: "test")
        #expect(model.failure == .keeperHasDevices)
        #expect(model.players.count == 2)
        #expect(await stacks.erasedSaves.isEmpty)
        #expect(await stacks.erased.isEmpty)
    }

    @Test func settingUpAnIdentityMakesItThePlayersAndReopens() async throws {
        let stacks = TestStacks(players: [Self.ines])
        let model = PlayersModel(stacks: stacks)
        await model.start()
        let app = try #require(model.app)
        app.open(.section(.friends))
        await app.identity.create(name: "Ines", deviceName: "Test Phone")
        await app.identity.confirmRecoveryPhraseSaved()
        try await eventually { await stacks.openCount == 2 }
        try await eventually { model.active?.person != nil }
        #expect(model.players.first?.person != nil)
        #expect(model.app?.section == .friends)
    }

    @Test func anIdentityThePlayerListNeverHeardOfIsTheirsFromTheNextLaunch() async throws {
        let burrow = FakeBurrow().burrow
        let me = PersonRef(burrow.identity.me)
        let openedAs = Mutex<[PersonRef?]>([])
        let stacks = TestStacks(players: [Self.ines]) { player throws(Reason) in
            openedAs.withLock { $0.append(player.person) }
            return await TestWorld.services(on: try await FakeScenario.standard().device, burrow: .ready(burrow), player: player)
        }
        let model = PlayersModel(stacks: stacks)
        await model.start()
        #expect(try await stacks.players.active().person == me)
        #expect(model.active?.person == me)
        #expect(openedAs.withLock { $0.last } == me, "saves sync to iCloud only for a part opened as the identity")
        #expect(await stacks.closeCount == stacks.openCount - 1)
        await model.reopen(resuming: nil)
        #expect(await stacks.openCount == 3, "only the first opening has to be repeated")
    }

    @Test func anUnrecordedIdentityOfAnotherPlayerStaysWithThatPlayer() async throws {
        let burrow = FakeBurrow().burrow
        let mira = Player(id: "mira", name: "Mira", avatar: Self.ines.avatar, person: PersonRef(burrow.identity.me), slot: UserSlot(rawValue: 2)!)
        let stacks = TestStacks(players: [Self.ines, mira]) { player throws(Reason) in
            await TestWorld.services(on: try await FakeScenario.standard().device, burrow: .ready(burrow), player: player)
        }
        let model = PlayersModel(stacks: stacks)
        await model.start()
        #expect(model.active?.id == Self.ines.id)
        #expect(model.failure == .identityInUse)
        #expect(try await stacks.players.all().map(\.person) == [nil, mira.person])
        #expect(await stacks.openCount == 1)
        #expect(await stacks.forgotten.isEmpty)
    }

    @Test func anOnlinePlayerFollowsTheirIdentitysProfile() async throws {
        let stacks = TestStacks(players: [Self.noor])
        let model = PlayersModel(stacks: stacks)
        await model.start()
        let app = try #require(model.app)
        guard case .ready(let burrow) = app.services.burrow else { Issue.record("not online"); return }
        let picture = PlayerAvatar(animal: "tortoise", color: "mint")
        try await burrow.identity.updateProfile(Profile(name: "Noor from Elsewhere", appFields: [PlayerAvatar.profileField: picture.profileValue]))
        try await eventually { model.players.first?.name == "Noor from Elsewhere" }
        #expect(model.players.first?.avatar == picture)
        #expect(model.active?.name == "Noor from Elsewhere")
        #expect(model.active?.avatar == picture)
    }

    @Test func anIdentitySetUpAfterAnEditCarriesTheEditedPicture() async throws {
        let stacks = TestStacks(players: [Self.ines])
        let model = PlayersModel(stacks: stacks)
        await model.start()
        let picture = PlayerAvatar(animal: "tortoise", color: "mint")
        await model.edit(Self.ines.id, name: "Ines", avatar: picture)
        let app = try #require(model.app)
        await app.identity.create(name: "Ines", deviceName: "Test Phone")
        let burrow = try #require(app.identity.burrow)
        #expect(PlayerAvatar(of: await burrow.identity.myProfile()) == picture)
    }

    @Test func anOnlinePlayersPhotoGoesIntoTheProfileAndAnOldOneIsDeleted() async throws {
        let stacks = TestStacks(players: [Self.noor])
        let model = PlayersModel(stacks: stacks)
        await model.start()
        let app = try #require(model.app)
        guard case .ready(let burrow) = app.services.burrow else { Issue.record("not online"); return }
        let first = try #require(await model.choosePhoto(Data("first photo".utf8)))
        var avatar = Self.noor.avatar
        avatar.photo = first
        await model.edit(Self.noor.id, name: "Noor", avatar: avatar)
        #expect(model.failure == nil)
        #expect(model.players.first?.avatar.photo == first)
        #expect(await burrow.identity.myProfile().avatar == first.file)

        let second = try #require(await model.choosePhoto(Data("second photo".utf8)))
        avatar.photo = second
        await model.edit(Self.noor.id, name: "Noor", avatar: avatar)
        #expect(await burrow.identity.myProfile().avatar == second.file)
        #expect(model.pictures.jpeg(of: first) == nil)
        #expect(model.pictures.jpeg(of: second) == Data("second photo".utf8))

        avatar.photo = nil
        await model.edit(Self.noor.id, name: "Noor", avatar: avatar)
        #expect(await burrow.identity.myProfile().avatar == nil)
        #expect(model.pictures.jpeg(of: second) == nil)
        #expect(model.players.first?.avatar.animal == Self.noor.avatar.animal)
    }

    @Test func aPhotoChosenOnAnotherDeviceIsFetchedHere() async throws {
        let stacks = TestStacks(players: [Self.noor])
        let model = PlayersModel(stacks: stacks)
        await model.start()
        let app = try #require(model.app)
        guard case .ready(let burrow) = app.services.burrow else { Issue.record("not online"); return }
        let bytes = Data("from the phone".utf8)
        try bytes.write(to: stacks.photosFolder.appendingPathComponent("elsewhere.jpg"))
        let file = try await burrow.files.add(.inPlace(FileLocation(root: AppFolder.pictures.rawValue, path: "elsewhere.jpg")), readers: .messageReaders)
        try await burrow.identity.updateProfile(Profile(name: "Noor", avatar: file, appFields: [PlayerAvatar.profileField: Self.noor.avatar.profileValue]))
        let photo = PlayerPhoto(file)
        try await eventually { model.players.first?.avatar.photo == photo }
        try await eventually { model.pictures.jpeg(of: photo) == bytes }
    }

    @Test func aPhotoThatCantBeReadIsNotKept() async throws {
        let model = PlayersModel(stacks: TestStacks(players: [Self.ines]))
        await model.start()
        #expect(await model.choosePhoto(Data()) == nil)
        #expect(model.failure == nil)
    }

    @Test func signingOutLeavesALocalPlayer() async throws {
        let stacks = TestStacks(players: [Self.noor])
        let model = PlayersModel(stacks: stacks)
        await model.start()
        #expect(model.app?.identity.isOnline == true)
        await model.signOut(for: "test")
        #expect(model.failure == nil)
        #expect(model.players.first?.person == nil)
        #expect(model.app?.identity.isOnline == false)
        #expect(await stacks.closesKeepingDownloads == 0, "a forgotten identity brings nothing any more")
    }

    @Test func theOnlyDeviceOfAnIdentitySignsOutOnlyForItsOwner() async throws {
        let stacks = TestStacks(players: [Self.noor])
        let model = PlayersModel(stacks: stacks)
        await model.start()
        guard case .ready(let burrow)? = model.app?.services.burrow else { Issue.record("not online"); return }
        try await burrow.identity.handOverKeeper(to: burrow.identity.thisDevice)
        for device in burrow.identity.devices.all where !device.isThisDevice { try await burrow.identity.removeDevice(device.id) }
        try await eventually { burrow.identity.devices.all.count == 1 && burrow.identity.devices.thisDevice?.isKeeper == true }
        await stacks.ownerCheck.setAnswer(.fails(.cancelled))
        await model.signOut(for: "test")
        #expect(await stacks.ownerCheck.asked == 1)
        #expect(model.failure == nil)
        #expect(model.app?.identity.isOnline == true)
        await stacks.ownerCheck.setAnswer(.passes)
        await model.signOut(for: "test")
        #expect(model.app?.identity.isOnline == false)
    }

    @Test func anOnlinePlayerWhoIsNotPlayingIsRemovedOnlyForTheOwner() async throws {
        let stacks = TestStacks(players: [Self.ines, Self.noor])
        let model = PlayersModel(stacks: stacks)
        await model.start()
        await stacks.ownerCheck.setAnswer(.fails(.cancelled))
        await model.remove(Self.noor.id, for: "test")
        #expect(model.failure == nil)
        #expect(model.players.count == 2)
        #expect(await stacks.forgotten.isEmpty)
    }

    @Test func editingAnOnlinePlayerKeepsTheChange() async throws {
        let stacks = TestStacks(players: [Self.noor])
        let model = PlayersModel(stacks: stacks)
        await model.start()
        let picture = PlayerAvatar(animal: "tortoise", color: "mint")
        await model.edit(Self.noor.id, name: "Noor B", avatar: picture)
        #expect(model.failure == nil)
        #expect(model.players.first?.name == "Noor B")
        #expect(model.players.first?.avatar == picture)
    }

    @Test func switchingFromARoomWaitsForAYesThenLeavesIt() async throws {
        let stacks = TestStacks(players: [Self.noor, Self.ines])
        let model = PlayersModel(stacks: stacks)
        await model.start()
        let app = try #require(model.app)
        await app.play.play(FakeSamples.lanternValley.title)
        let room = try #require(await app.play.openRoom(access: .allFriends, capacity: 4))
        await model.choose(Self.ines.id)
        #expect(model.awaitingRoomExit?.id == Self.ines.id)
        #expect(model.active?.id == Self.noor.id)
        model.awaitingRoomExit = nil
        await model.leaveRoomsAndSwitch(to: Self.ines.id)
        #expect(model.active?.id == Self.ines.id)
        #expect(await app.services.rooms.joined().contains(room) == false)
    }
}
