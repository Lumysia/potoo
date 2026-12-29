import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooSaves

/// A player's devices with iCloud and two folders they can pick.
private struct Setup {
    let scenario: FakeScenario
    let shared = FakeSaveCloud(name: "shared"), other = FakeSaveCloud(name: "other")
    let folders: PickableFolders
    let phone: Station

    var iCloud: FakeSaveCloud { scenario.cloud }
    static let mine = SavePart.player(.primary)
    static let me = SaveOwner.person(FakeScenario.player)
    static let folder = SaveSyncTarget.folder(URL(fileURLWithPath: "/picked/Shared"))
    static let another = SaveSyncTarget.folder(URL(fileURLWithPath: "/picked/Other"))

    init(withICloud: Bool = true) async throws {
        scenario = try await FakeScenario.standard()
        folders = PickableFolders(["Shared": shared, "Other": other])
        for cloud in [shared, other] { await scenario.device.engine.use(cloud) }
        phone = try Station(scenario.device, cloud: scenario.cloud, places: SavePlaces(iCloud: withICloud ? scenario.cloud : nil, folders: folders))
    }

    func device(_ kind: DeviceClass = .mac, withICloud: Bool = true, installing: Bool = true) async throws -> Station {
        try await Station.new(kind, beside: scenario, places: SavePlaces(iCloud: withICloud ? iCloud : nil, folders: folders), reaching: [shared, other], installing: installing)
    }

    func save(in cloud: FakeSaveCloud) async -> String? {
        await cloud.stored(game.title, owner: Self.me).map { String(decoding: $0.data, as: UTF8.self) }
    }
}

@Suite(.timeLimit(.minutes(1))) struct ChoiceTests {
    @Test func iCloudIsUsedWithoutChoosingAndNothingIsWritten() async throws {
        let setup = try await Setup()
        #expect(await setup.phone.saves.state() == SaveSyncState(choice: .iCloud, offersICloud: true))
        try await setup.phone.play(saving: "day2")
        #expect(await setup.save(in: setup.iCloud) == "day2")
        #expect(try await setup.phone.saveDatabase.read { try SavesTables.place(in: $0) } == nil)
    }

    @Test func aCopyWithoutICloudHasNothingChosenAndKeepsSavesHere() async throws {
        let setup = try await Setup(withICloud: false)
        try await setup.phone.play(saving: "day2")
        #expect(await setup.phone.saves.state() == SaveSyncState(choice: nil, offersICloud: false))
        #expect(await setup.save(in: setup.iCloud) == nil)
        await #expect(throws: Reason.saveICloudMissing) { try await setup.phone.saves.choose(.iCloud) }
        #expect(await setup.phone.saves.state().choice == nil)
    }

    @Test(arguments: [false, true]) func aLaterCopyWithoutICloudSaysSo(hasChosen: Bool) async throws {
        let setup = try await Setup()
        try await setup.phone.play(saving: "day2")
        if hasChosen { try await setup.phone.saves.choose(.iCloud) }
        let later = try setup.phone.restarted(places: SavePlaces(iCloud: nil, folders: setup.folders))
        #expect(await later.saves.state() == SaveSyncState(choice: .iCloud, trouble: .saveICloudMissing, offersICloud: false))
        try await later.play(RecordedDecisions(choosing: nil), saving: "day3")
        #expect(await setup.save(in: setup.iCloud) == "day2")
    }

    /// Another player's session on this device sent this one's entries to that player's folder.
    @Test func anotherPlayersFolderIsNotTakenForICloud() async throws {
        let setup = try await Setup(withICloud: false)
        try await setup.phone.saves.choose(Setup.folder)
        try await setup.phone.play(saving: "day2")
        let fresh = try Station(setup.scenario.device, cloud: setup.iCloud, places: SavePlaces(iCloud: nil, folders: setup.folders), deviceDatabase: setup.phone.deviceDatabase)
        #expect(await fresh.saves.state().choice == nil)
    }

    @Test func aTroubleOfTheChosenPlaceIsTold() async throws {
        let setup = try await Setup()
        await setup.iCloud.setStatus(.signedOut)
        #expect(await setup.phone.saves.state().trouble == .cloudUnavailable.with(["step": "account"]))
        try await setup.phone.saves.choose(Setup.folder)
        #expect(await setup.phone.saves.state() == SaveSyncState(choice: .folder("Shared"), offersICloud: true))
        await setup.shared.setStatus(.unavailable(.saveFolderMissing))
        #expect(await setup.phone.saves.state().trouble == .saveFolderMissing)
    }

    @Test func everythingGoesAlongAndAnotherDeviceStartsWithoutAQuestion() async throws {
        let setup = try await Setup()
        let pad = try await setup.device(.iPad)
        try await pad.play(saving: "day2")
        try await pad.play(saving: "day3")
        let phone = try await setup.device(.iPhone, installing: false)
        try await phone.saves.choose(Setup.folder)
        #expect(await setup.save(in: setup.shared) == "day3")
        #expect(await setup.save(in: setup.iCloud) == "day3")
        #expect(try await setup.shared.lineage(of: game.title, owner: Setup.me, as: Setup.mine).entries.map(\.id).sorted() == setup.iCloud.lineage(of: game.title, owner: Setup.me, as: Setup.mine).entries.map(\.id).sorted())
        #expect(try await phone.saves.titles().isEmpty)

        let mac = try await setup.device(withICloud: false), decisions = RecordedDecisions(choosing: nil)
        try await mac.saves.choose(Setup.folder)
        try await mac.play(decisions, saving: "day4")
        #expect(await decisions.questions.isEmpty)
        #expect(await mac.fake.engine.localSaveData(of: game.title) == Data("day4".utf8))
        #expect(await setup.save(in: setup.shared) == "day4")
    }

    @Test func theDevicesSaveGoesAlongToo() async throws {
        let setup = try await Setup()
        await setup.phone.fake.engine.setSaveKinds([.player, .device], of: game.title)
        let owner = SaveOwner.device(of: FakeScenario.player), there = Data("camp".utf8)
        try await setup.iCloud.append(SaveLineageEntry(title: game.title, part: .device, digest: FakeDigest.of(there), parents: [], device: "pad", gameBuild: nil, at: Date(), origin: .played), owner: owner, by: "pad")
        await setup.iCloud.serverKeeps(there, version: SaveVersion(digest: FakeDigest.of(there), modified: Date()), of: game.title, owner: owner)
        try await setup.phone.saves.choose(Setup.folder)
        #expect(await setup.shared.stored(game.title, owner: owner)?.data == there)
    }

    @Test func aMoveCutShortChangesNothingAndGoesOnTheNextTime() async throws {
        let setup = try await Setup(), phone = setup.phone
        try await phone.play(saving: "day2")
        await setup.shared.refuseEntries(true)
        await #expect(throws: Reason.cloudUnavailable) { try await phone.saves.choose(Setup.folder) }
        #expect(await phone.saves.state().choice == .iCloud)
        try await phone.play(saving: "day3")
        #expect(await setup.save(in: setup.iCloud) == "day3")
        #expect(await setup.save(in: setup.shared) == nil)
        await setup.shared.refuseEntries(false)
        try await phone.saves.choose(Setup.folder)
        #expect(await setup.save(in: setup.shared) == "day3")
    }

    @Test func aPlaceThatIsNotThereIsNotChosen() async throws {
        let setup = try await Setup()
        await setup.shared.setStatus(.unavailable(.saveFolderMissing))
        await #expect(throws: Reason.saveFolderMissing) { try await setup.phone.saves.choose(Setup.folder) }
        await #expect(throws: Reason.saveFolderUnfit) { try await setup.phone.saves.choose(.folder(URL(fileURLWithPath: "/picked/Camera"))) }
        #expect(await setup.phone.saves.state().choice == .iCloud)
        #expect(try await setup.phone.saveDatabase.read { try SavesTables.place(in: $0) } == nil)
    }

    @Test func aPlaceThatIsGoneCanBeLeft() async throws {
        let setup = try await Setup(), phone = setup.phone
        try await phone.play(saving: "day2")
        await setup.iCloud.setStatus(.unavailable(.cloudUnavailable))
        try await phone.saves.choose(Setup.folder)
        #expect(await setup.save(in: setup.shared) == "day2")
    }

    @Test func progressTheNewPlaceHasByItselfStaysAndTheNextLaunchAsks() async throws {
        let setup = try await Setup(), mac = try await setup.device(withICloud: false)
        try await setup.phone.play(saving: "day2")
        try await mac.saves.choose(Setup.folder)
        try await mac.play(saving: "elsewhere")

        let pad = try await setup.device(.iPad)
        try await pad.saves.choose(Setup.folder)
        #expect(await setup.save(in: setup.shared) == "elsewhere")
        #expect(await setup.save(in: setup.iCloud) == "day2")
        #expect(await pad.fake.engine.localSaveData(of: game.title) == Data("day2".utf8))
        let decisions = RecordedDecisions(choosing: .cloud)
        try await pad.play(decisions)
        #expect(await decisions.questions.count == 1)
        #expect(await pad.fake.engine.localSaveData(of: game.title) == Data("elsewhere".utf8))
        #expect(try await pad.snapshots().map(\.digest).contains(FakeDigest.of(Data("day2".utf8))))
    }

    @Test func aSaveThatCannotComeOntoThisDeviceIsKeptAsABackup() async throws {
        let setup = try await Setup(), mac = try await setup.device(withICloud: false)
        try await setup.phone.play(saving: "day2")
        try await mac.saves.choose(Setup.folder)
        try await mac.play(saving: "elsewhere")

        let pad = try await setup.device(.iPad)
        await setup.iCloud.setStatus(.signedOut)
        try await pad.play(saving: "third")
        await setup.iCloud.setStatus(.available)
        try await pad.saves.choose(Setup.folder)
        #expect(await pad.fake.engine.localSaveData(of: game.title) == Data("third".utf8))
        #expect(await setup.save(in: setup.shared) == "elsewhere")
        #expect(try await pad.snapshots().map(\.digest).contains(FakeDigest.of(Data("day2".utf8))))
    }

    @Test func anOlderSaveInTheNewPlaceIsReplacedAndANewerOneStays() async throws {
        let setup = try await Setup(), phone = setup.phone
        try await phone.play(saving: "day2")
        try await phone.saves.choose(Setup.folder)
        try await phone.play(saving: "day3")
        try await phone.saves.choose(.iCloud)
        #expect(await setup.save(in: setup.iCloud) == "day3")

        try await phone.play(saving: "day4")
        #expect(await setup.save(in: setup.shared) == "day3")
        let pad = try await setup.device(.iPad)
        try await pad.saves.choose(Setup.folder)
        #expect(await setup.save(in: setup.shared) == "day4")
        #expect(try await pad.saves.check(game.title, part: Setup.mine, expected: nil) == .ready(SaveDecision(choice: .cloud, against: FakeDigest.of(Data("day4".utf8)))))
        try await pad.saves.choose(.iCloud)
        try await pad.play(saving: "day5")
        try await phone.saves.choose(Setup.folder)
        #expect(await setup.save(in: setup.shared) == "day5")
    }

    @Test func aSaveSomebodyWentBackToInTheNewPlaceStays() async throws {
        let setup = try await Setup(), phone = setup.phone, pad = try await setup.device(.iPad)
        try await phone.play(saving: "a")
        try await phone.play(saving: "b")
        try await phone.saves.choose(Setup.folder)
        try await phone.saves.restore(try #require(try await phone.snapshots().first { $0.digest == FakeDigest.of(Data("a".utf8)) }))
        await phone.saves.sendWaiting()
        #expect(await setup.save(in: setup.shared) == "a")

        try await pad.saves.choose(Setup.folder)
        #expect(await setup.save(in: setup.shared) == "a")
        #expect(await setup.save(in: setup.iCloud) == "b")
        let decisions = RecordedDecisions(choosing: nil)
        try await phone.play(decisions)
        #expect(await decisions.questions.isEmpty)
    }

    @Test func aSaveSomebodyWentBackToInTheOldPlaceIsOffered() async throws {
        let setup = try await Setup(), phone = setup.phone, mac = try await setup.device(), pad = try await setup.device(.iPad)
        try await phone.play(saving: "a")
        try await phone.play(saving: "b")
        try await mac.saves.choose(Setup.folder)
        try await mac.play(saving: "c")
        try await phone.saves.restore(try #require(try await phone.snapshots().first { $0.digest == FakeDigest.of(Data("a".utf8)) }))
        await phone.saves.sendWaiting()

        try await pad.saves.choose(Setup.folder)
        #expect(await setup.save(in: setup.shared) == "c")
        #expect(await pad.fake.engine.localSaveData(of: game.title) == Data("a".utf8))
        let decisions = RecordedDecisions(choosing: .local)
        try await pad.play(decisions)
        #expect(await decisions.questions.count == 1)
        #expect(await setup.save(in: setup.shared) == "a")
    }

    @Test func aSaveSomebodyWentBackToIsKeptBesideNewerProgressHere() async throws {
        let setup = try await Setup(), phone = setup.phone, mac = try await setup.device(withICloud: false), pad = try await setup.device(.iPad)
        try await phone.play(saving: "a")
        try await phone.play(saving: "b")
        try await mac.saves.choose(Setup.folder)
        try await mac.play(saving: "elsewhere")
        try await pad.play()
        await setup.iCloud.setStatus(.signedOut)
        try await pad.play(saving: "c")
        await setup.iCloud.setStatus(.available)
        try await phone.saves.restore(try #require(try await phone.snapshots().first { $0.digest == FakeDigest.of(Data("a".utf8)) }))
        await phone.saves.sendWaiting()
        #expect(await setup.save(in: setup.iCloud) == "a")

        try await pad.saves.choose(Setup.folder)
        #expect(await pad.fake.engine.localSaveData(of: game.title) == Data("c".utf8))
        #expect(await setup.save(in: setup.shared) == "elsewhere")
        #expect(try await pad.snapshots().map(\.digest).contains(FakeDigest.of(Data("a".utf8))))
    }

    @Test func aSaveMadeElsewhereDuringTheMoveNeverComesWithoutItsHistory() async throws {
        let setup = try await Setup(), mac = try await setup.device(), pad = try await setup.device(.iPad)
        try await setup.phone.play(saving: "a")
        await setup.iCloud.afterReadingHistory { _ = try? await mac.play(RecordedDecisions(choosing: nil), saving: "b") }
        await #expect(throws: Reason.cloudChanged) { try await pad.saves.choose(Setup.folder) }
        #expect(await setup.save(in: setup.iCloud) == "b")
        #expect(await setup.save(in: setup.shared) == nil)
        #expect(await pad.saves.state().choice == .iCloud)
        try await pad.saves.choose(Setup.folder)
        #expect(await setup.save(in: setup.shared) == "b")
        #expect(try await setup.shared.lineage(of: game.title, owner: Setup.me, as: Setup.mine).knows(FakeDigest.of(Data("b".utf8))))
    }

    @Test func whatOtherDevicesPlayedIsRememberedWhileSavesStayHere() async throws {
        let setup = try await Setup(), phone = setup.phone, mac = try await setup.device()
        try await phone.play(saving: "a")
        try await mac.play(saving: "b")
        try await phone.play(RecordedDecisions(choosing: nil), saving: "c")
        try await phone.saves.choose(.thisDevice)
        try await phone.saves.choose(Setup.folder)
        #expect(await setup.save(in: setup.shared) == "c")
        #expect(try await phone.lineage().heads.count == 1)
    }

    @Test func aSaveWhoseHistoryCameFirstIsNotReplaced() async throws {
        let setup = try await Setup(), phone = setup.phone
        try await phone.play(saving: "day2")
        let late = SaveLineageEntry(id: "late", title: game.title, part: Setup.mine, digest: FakeDigest.of(Data("late".utf8)), parents: [], device: "mac", gameBuild: nil, at: Date(), origin: .played)
        try await setup.shared.append(late, owner: Setup.me, by: "mac")
        try await phone.saves.choose(Setup.folder)
        #expect(await setup.save(in: setup.shared) == nil)
        #expect(await phone.fake.engine.localSaveData(of: game.title) == Data("day2".utf8))
    }

    @Test func anOlderSaveIsNotReplacedWhileANewerOneIsOnItsWayThere() async throws {
        let setup = try await Setup(), phone = setup.phone
        try await phone.play(saving: "day2")
        try await phone.saves.choose(Setup.folder)
        try await phone.saves.choose(.iCloud)
        try await phone.play(saving: "day3")
        let day2 = try #require(try await setup.shared.lineage(of: game.title, owner: Setup.me, as: Setup.mine).version(of: FakeDigest.of(Data("day2".utf8))))
        let late = SaveLineageEntry(id: "late", title: game.title, part: Setup.mine, digest: FakeDigest.of(Data("late".utf8)), parents: [day2.id], device: "mac", gameBuild: nil, at: Date(), origin: .played)
        try await setup.shared.append(late, owner: Setup.me, by: "mac")
        try await phone.saves.choose(Setup.folder)
        #expect(await setup.save(in: setup.shared) == "day2")
        #expect(await phone.fake.engine.localSaveData(of: game.title) == Data("day3".utf8))
    }

    @Test func aGamePlayedDuringTheMoveIsSentToTheNewPlace() async throws {
        let setup = try await Setup(), phone = setup.phone
        try await phone.play(saving: "day2")
        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: RecordedDecisions(choosing: nil))
        let session = try #require(await phone.fake.engine.session(id))
        await session.becomePlayable()
        try await phone.saves.choose(Setup.folder)
        #expect(await setup.save(in: setup.shared) == "day2")
        await session.commitSave(Data("day3".utf8))
        await session.end(.exited)
        await phone.sessions.waitUntilSettled(id)
        await phone.saves.sendWaiting()
        #expect(await setup.save(in: setup.shared) == "day3")
    }

    @Test func savesStayOnThisDeviceUntilAPlaceIsChosenAgain() async throws {
        let setup = try await Setup(), phone = setup.phone
        try await phone.play(saving: "day2")
        try await phone.saves.choose(.thisDevice)
        #expect(await phone.saves.state() == SaveSyncState(choice: .thisDevice, offersICloud: true))
        try await phone.play(saving: "day3")
        #expect(await setup.save(in: setup.iCloud) == "day2")
        try await phone.saves.choose(.iCloud)
        #expect(await setup.save(in: setup.iCloud) == "day3")
    }

    @Test func aDamagedSaveDoesNotHoldUpTheOthers() async throws {
        let setup = try await Setup(), racers = FakeSamples.harborRacers.title
        await setup.iCloud.damageSave(of: game.title, owner: Setup.me)
        let there = Data("lap 3".utf8)
        try await setup.iCloud.append(SaveLineageEntry(title: racers, part: Setup.mine, digest: FakeDigest.of(there), parents: [], device: "pad", gameBuild: nil, at: Date(), origin: .played), owner: Setup.me, by: "pad")
        await setup.iCloud.serverKeeps(there, version: SaveVersion(digest: FakeDigest.of(there), modified: Date()), of: racers, owner: Setup.me)
        try await setup.phone.saves.choose(Setup.folder)
        #expect(await setup.shared.stored(racers, owner: Setup.me)?.data == there)
    }

    /// Another device with a newer Potoo put it there.
    @Test func aGameThisVersionDoesNotKnowDoesNotHoldUpTheOthers() async throws {
        let setup = try await Setup()
        try await setup.phone.play(saving: "day2")
        await setup.iCloud.serverKeeps(Data("quest".utf8), version: SaveVersion(digest: "quest", modified: Date()), of: Station.newer, owner: Setup.me)
        try await setup.phone.saves.choose(Setup.folder)
        #expect(await setup.save(in: setup.shared) == "day2")
        #expect(await setup.shared.stored(Station.newer, owner: Setup.me) == nil)
        #expect(await setup.iCloud.stored(Station.newer, owner: Setup.me) != nil)
    }

    @Test func theChoiceAndItsRenewedFolderAreKept() async throws {
        let setup = try await Setup(), phone = setup.phone
        try await phone.saves.choose(Setup.folder)
        #expect(await try phone.restarted().saves.state().choice == .folder("Shared"))
        guard case .folder(var kept) = try await phone.saveDatabase.read({ try SavesTables.place(in: $0) }) else { throw Reason.notFound }
        kept.bookmark = Data("Other".utf8)
        await setup.folders.renew(kept)
        try await phone.restarted().play(saving: "day2")
        #expect(await setup.save(in: setup.other) == "day2")

        try await phone.saves.choose(Setup.another)
        await setup.folders.renew(kept)
        #expect(await phone.saves.state().choice == .folder("Other"))
        #expect(await try phone.restarted().saves.state().choice == .folder("Other"))
        try await phone.saves.choose(.thisDevice)
        await setup.folders.renew(kept)
        #expect(try await phone.saveDatabase.read { try SavesTables.place(in: $0) } == .thisDevice)
    }

    @Test func changesFollowTheChoice() async throws {
        let setup = try await Setup(), phone = setup.phone
        try await phone.play(saving: "day2")
        var changes = phone.saves.changes().makeAsyncIterator()
        try await phone.saves.choose(Setup.folder)
        while await changes.next() != .changed(game.title) {}
        let racers = FakeSamples.harborRacers.title
        await setup.shared.serverKeeps(Data("lap".utf8), version: SaveVersion(digest: "lap", modified: Date()), of: racers, owner: Setup.me)
        while let change = await changes.next() { if change == .changed(racers) { break } }
    }

    @Test func aPlayerWithoutAnIdentityHasNothingToChoose() async throws {
        let setup = try await Setup()
        let guest = try Station(setup.scenario.device, cloud: setup.iCloud, player: Player(id: "guest", name: "Guest", avatar: PlayerAvatar(animal: "cat", color: "blue"), person: nil))
        #expect(await guest.saves.state().choice == nil)
        await #expect(throws: Reason.noOnlineIdentity) { try await guest.saves.choose(.iCloud) }
    }
}
