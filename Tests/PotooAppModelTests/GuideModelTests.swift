import BurrowCore
import Foundation
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing
@testable import PotooAppModel

@Suite(.timeLimit(.minutes(1)))
struct GuideModelTests {
    static let stranger = Player(id: "stranger", name: "Player 1", avatar: PlayerAvatar(animal: "cat", color: "blue"), added: Date(timeIntervalSince1970: 1))
    static let online = PlayersModelTests.noor

    @MainActor
    private struct Device {
        let stacks: TestStacks
        let players: PlayersModel
        let mac: FakeThisMacHost?
        let files: FakeSystemFiles

        init(_ player: Player = stranger, on deviceClass: DeviceClass, guide: GuideProgress = GuideProgress(), signing: GameSigningState = GameSigningState(isRequired: false), saveSync: FakeSaveSync = FakeSaveSync()) async {
            let mac = deviceClass == .mac ? FakeThisMacHost() : nil, files = FakeSystemFiles(), signer = FakeGameSigning(signing)
            stacks = TestStacks(players: [player], deviceClass: deviceClass, guide: guide, adjusting: { services in
                services.thisMac = mac
                services.systemFiles = files
                services.gameSigning = signer
                services.saveSync = saveSync
            })
            self.mac = mac
            self.files = files
            players = PlayersModel(stacks: stacks)
            await players.start()
        }

        func guide() throws -> GuideModel { try #require(players.guide) }

        func proceed(to page: GuidePage, _ location: SourceLocation = #_sourceLocation) async throws {
            let guide = try guide()
            await guide.proceed()
            #expect(guide.page == page, sourceLocation: location)
        }

        func goOnline() async throws {
            let identity = try guide().parts.app.identity
            await identity.create(name: "Robin", deviceName: "Test Device")
            try await eventually { try guide().page == .recoveryPhrase }
            #expect(try !guide().canGoBack)
            await identity.confirmRecoveryPhraseSaved()
            try await eventually { try guide().page != .recoveryPhrase && players.app != nil }
        }

        func stored() async -> GuideProgress {
            await players.guides.saved()
            return await stacks.players.guide()
        }
    }

    @Test func aStrangerOnAMacComesFromWelcomeToTheGamesOfTheirOwnMac() async throws {
        let device = await Device(on: .mac)
        let guide = try device.guide()
        #expect(guide.page == .welcome && guide.fraction == 0)
        try await device.proceed(to: .start)
        try await device.proceed(to: .you)
        try await device.proceed(to: .identity)
        #expect(guide.undone.contains(guide.page))
        try await device.goOnline()
        #expect(guide === device.players.guide, "the guide stays while the player is opened again")
        #expect(guide.parts.app === device.players.app)
        #expect(guide.path == [.you, .buildHost], "what was for an offline player is off the way back")
        #expect(guide.undone.contains(guide.page))

        await guide.parts.hosts?.thisMac?.turnOn()
        #expect(!guide.undone.contains(guide.page))
        try await device.proceed(to: .storage)
        try await device.proceed(to: .consoleFiles)
        try await device.files.importKeys(from: URL(filePath: "/prod.keys"))
        try await device.files.importSystemData(from: URL(filePath: "/system"))
        try await device.proceed(to: .macNeeds)
        try await device.proceed(to: .gameFolders)
        await guide.parts.hosts?.thisMac?.addGameFolders([URL(filePath: "/Games", directoryHint: .isDirectory)])
        try await device.proceed(to: .saves)
        try await device.proceed(to: .sharing)
        try await device.proceed(to: .permissions)
        await guide.parts.app.permissions.ask(for: .notifications)
        try await device.proceed(to: .ready)
        #expect(guide.fraction == 1)
        #expect(guide.undone == [.macNeeds], "without an engine there is no game to choose")
        guide.open(.macNeeds)
        #expect(guide.page == .macNeeds)
        try await device.proceed(to: .ready)
        #expect(guide.path.count { $0 == .ready } == 1)

        let version = EngineVersion(name: "1.0", commit: "c1")
        await device.mac?.report([HostEngine(traits: FakeSamples.engine, versions: [version], current: "c1")])
        await guide.parts.hosts?.thisMac?.reload()
        #expect(guide.undone == [.firstGame])
        guide.open(.firstGame)
        try await device.proceed(to: .ready)
        await guide.proceed()
        #expect(device.players.guide == nil)
        #expect(await device.stored() == GuideProgress(standing: .finished))
    }

    @Test func aMacWhoseEngineNeedsHelpSaysSoUntilItHasOne() async throws {
        let device = await Device(on: .mac)
        let mac = try #require(device.mac)
        for page in [GuidePage.start, .you, .identity] { try await device.proceed(to: page) }
        try await device.goOnline()
        let guide = try device.guide()
        let following = Task { await guide.follow() }
        defer { following.cancel() }
        await guide.parts.hosts?.thisMac?.turnOn()
        await mac.report([HostEngine(traits: FakeSamples.engine, versions: [], current: nil)])
        try await eventually { guide.parts.hosts?.thisMac?.engines.isEmpty == false }
        for page in [GuidePage.storage, .consoleFiles, .macNeeds] { try await device.proceed(to: page) }
        #expect(!guide.undone.contains(guide.page), "an engine still being looked up needs nobody")

        await mac.report([HostEngine(traits: FakeSamples.engine, versions: [], current: nil, problem: .offline)])
        try await eventually { guide.undone.contains(guide.page) }
        #expect(guide.undone.contains(.macNeeds))

        let version = EngineVersion(name: "1.0", commit: "c1")
        await mac.report([HostEngine(traits: FakeSamples.engine, versions: [version], current: "c1")])
        try await eventually { !guide.undone.contains(guide.page) }
    }

    @Test func somebodyWhoStaysOfflineIsOnlyAskedWhatWorksOffline() async throws {
        let device = await Device(on: .iPhone)
        for page in [GuidePage.start, .you, .identity, .permissions, .accent, .controller, .ready] {
            try await device.proceed(to: page)
        }
        #expect(try device.guide().undone == [.identity, .permissions])
        await (try device.guide()).proceed()
        #expect(await device.stored() == GuideProgress(standing: .finished, asksForNotices: false))
    }

    @Test func anIdentityFromAnotherDeviceBringsItsNameAndItsMac() async throws {
        let device = await Device(on: .iPad)
        let guide = try device.guide()
        try await device.proceed(to: .start)
        guide.bringIdentity()
        #expect(guide.page == .bringIdentity && guide.parts.app.identity.step == .choose)
        #expect(guide.path == [.start, .bringIdentity])
        guide.goBack(to: [.start])
        #expect(guide.page == .start && guide.parts.app.identity.step == nil)

        guide.bringIdentity(recovering: true)
        #expect(guide.parts.app.identity.step == .recover)
        guide.bringingFailed()
        #expect(guide.page == .bringIdentity, "a wrong phrase is corrected where it was typed")
        guide.goBack(to: [.start])

        guide.bringIdentity()
        let linking = Task { await guide.parts.app.identity.link(deviceName: "Test iPad") }
        try await eventually { guide.parts.app.identity.step != .choose }
        while guide.parts.app.identity.burrow == nil {
            if case .compareWords(_, confirmed: false) = guide.parts.app.identity.step { await guide.parts.app.identity.confirmWords(match: true) }
            await Task.yield()
        }
        await linking.value
        try await eventually { guide.page == .buildHost }
        #expect(guide.path == [.buildHost])
    }

    @Test func whatIsSettledIsPassedOnAFirstRunAndShownWhenAskedFor() async throws {
        let signed = GameSigningState(isRequired: true, certificate: FakeGameSigning.sample)
        let device = await Device(Self.online, on: .iPhone, signing: signed)
        for page in [GuidePage.saves, .sharing, .permissions, .accent, .controller, .ready] {
            try await device.proceed(to: page)
        }
        await (try device.guide()).proceed()
        let finished = await device.stored()

        await device.players.showGuide()
        let replay = try device.guide()
        #expect(replay.isReplay)
        for page in [GuidePage.you, .buildHost, .gameSigning, .saves, .firstGame, .sharing, .permissions, .accent, .controller, .ready] {
            try await device.proceed(to: page)
        }
        await replay.proceed()
        #expect(device.players.guide == nil)
        #expect(await device.stored() == finished)
    }

    @Test func whereSavesSyncIsLeftForLaterUntilItIsChosen() async throws {
        let sync = FakeSaveSync(SaveSyncState(choice: nil, offersICloud: false))
        let device = await Device(Self.online, on: .iPhone, saveSync: sync)
        let guide = try device.guide()
        let model = try #require(guide.parts.app.saveSync)
        try await device.proceed(to: .saves)
        await model.reload()
        #expect(guide.undone.contains(guide.page) && guide.undone.contains(.saves))
        #expect(await sync.chosen.isEmpty, "showing the page chooses nothing")

        await sync.hold(true)
        let choosing = Task { await model.choose(.folder(URL(filePath: "/Saves", directoryHint: .isDirectory))) }
        try await eventually { model.isWorking }
        #expect(!guide.undone.contains(guide.page), "it is chosen and the saves are being copied")
        try await device.proceed(to: .sharing)
        await sync.hold(false)
        await choosing.value
        #expect(model.choice == .folder("Saves") && !guide.undone.contains(.saves))

        await sync.set(SaveSyncState(choice: .folder("Saves"), trouble: .saveFolderDisconnected, offersICloud: false))
        await model.reload()
        #expect(!guide.undone.contains(.saves), "a drive that isn't connected comes back by itself")
        await sync.set(SaveSyncState(choice: .iCloud, trouble: .cloudUnavailable.with(["step": "account"]), offersICloud: true))
        await model.reload()
        #expect(guide.undone.contains(.saves))
    }

    @Test func aDeviceInUseNeverShowsItByItself() async throws {
        let device = await Device(Self.online, on: .iPhone, guide: .inUse)
        #expect(device.players.guide == nil && !device.players.guideWaits)
        await device.players.reopen(resuming: nil)
        #expect(device.players.guide == nil)
    }

    @Test func itGoesOnWhereTheAppWasQuit() async throws {
        let first = await Device(on: .iPhone)
        for page in [GuidePage.start, .you, .identity] { try await first.proceed(to: page) }
        let stored = await first.stored()
        #expect(stored == GuideProgress(page: "identity"))

        let next = await Device(on: .iPhone, guide: stored)
        #expect(try next.guide().path == [.identity])
        let settled = await Device(Self.online, on: .iPhone, guide: stored)
        #expect(try settled.guide().path == [.saves], "the page it stopped at means nothing any more")
        let unknown = await Device(on: .iPhone, guide: GuideProgress(page: "a later version's page"))
        #expect(try unknown.guide().page == .welcome)
    }

    @Test func leftForLaterItWaitsWithoutComingBackByItself() async throws {
        let device = await Device(on: .iPhone)
        for page in [GuidePage.start, .you] { try await device.proceed(to: page) }
        try device.guide().finishLater()
        #expect(device.players.guide == nil && device.players.guideWaits)
        let stored = await device.stored()
        #expect(stored == GuideProgress(standing: .later, page: "you"))

        let next = await Device(on: .iPhone, guide: stored)
        #expect(next.players.guide == nil && next.players.guideWaits)
        await next.players.showGuide()
        #expect(try next.guide().path == [.you] && !next.guide().isReplay)
        #expect(!next.players.guideWaits)
    }

    @Test func theAppAsksForNotificationsOnlyOnceTheGuideIsOver() async throws {
        let device = await Device(Self.online, on: .iPhone)
        let app = try #require(device.players.app)
        let running = Task { await app.run() }
        defer { running.cancel() }
        let notifier = app.services.system.notifier
        for page in [GuidePage.saves, .sharing, .permissions] { try await device.proceed(to: page) }
        #expect(await notifier.permission() == .undecided)
        try await device.proceed(to: .accent)
        try device.guide().finish()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await notifier.permission() == .undecided, "passed the question, so nobody asks again")

        let other = await Device(Self.online, on: .iPhone)
        let otherApp = try #require(other.players.app)
        let otherRunning = Task { await otherApp.run() }
        defer { otherRunning.cancel() }
        try other.guide().finishLater()
        try await eventually { await otherApp.services.system.notifier.permission() == .allowed }
    }

    @Test func linksWaitOrGoToTheirPage() async throws {
        let device = await Device(Self.online, on: .iPhone)
        let guide = try device.guide(), app = try #require(device.players.app)
        let game = FakeSamples.lanternValley.title
        device.players.open(AppRoute.game(game).url)
        device.players.open(AppRoute.addBuildHost(FriendCode("FAKE-HOST-CODE-0001")).url)
        #expect(app.paths[.library] == nil && app.presented == nil)
        try await device.proceed(to: .buildHost)
        #expect(guide.hostCode != nil)
        guide.finish()
        #expect(app.paths[.library] == [.game(game)])
    }

    @Test func movingTheGamesLeavesTheGuideOnItsPage() async throws {
        let device = await Device(on: .mac)
        for page in [GuidePage.start, .you, .identity, .storage] { try await device.proceed(to: page) }
        await device.players.reopen(resuming: nil)
        let guide = try device.guide()
        #expect(guide.page == .storage && guide.parts.app === device.players.app)
    }

    @Test(arguments: DeviceClass.allCases) func theProgressOnlyGrows(on device: DeviceClass) {
        let order = GuidePage.order(on: device)
        #expect(order.first == .welcome && order.last == .ready && !order.contains(.bringIdentity))
        #expect(order.contains(.storage) == (device == .mac) && order.contains(.accent) == (device != .mac))
    }
}
