import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct InstallScreensTests {
    let lantern = FakeSamples.lanternValley
    let racers = FakeSamples.harborRacers
    let engines = EngineChoices(device: .iPhone, offers: FakeSamples.catalog().engines)

    @Test func aPlanStartsFromTheLatestVersionWithEveryAddOn() {
        let plan = InstallPlan(game: lantern, host: FakeScenario.hostPerson, engines: engines)
        #expect(plan.version?.display == "1.2.0")
        #expect(plan.choice().dlc == lantern.dlc.map(\.digest))
        #expect(plan.choice().update == lantern.versions.last?.update)
    }

    @Test func aPlanFromAChoiceKeepsItsVersionAndMods() throws {
        let mods = [ModSelection(entry: "autumn", version: 1, kind: .resourceMod, files: [])]
        let choice = PlayChoice(title: lantern.title, host: FakeScenario.hostPerson, base: lantern.base, update: nil, dlc: [], mods: mods, chosen: Date())
        let plan = try #require(InstallPlan(game: lantern, current: choice, engines: engines))
        #expect(plan.version?.display == "1.0.0")
        #expect(plan.addOns.isEmpty)
        #expect(plan.choice().mods == mods)
        #expect(InstallPlan(game: racers, current: choice, engines: engines) == nil)
    }

    @Test func anEngineIsChosenFromWhatTheHostOffersForThisDevice() throws {
        var newer = lantern
        newer.versions[0].engines = ["other": [.iPhone]]
        newer.versions[1].engines = ["fake": [.iPhone, .mac], "other": [.mac]]
        let fake = EngineOffer(traits: FakeSamples.engine, versions: [EngineVersion(name: "1.0", commit: "c1"), EngineVersion(name: "1.0+potoo.1", commit: "c2")], current: "c2")
        var traits = FakeSamples.engine
        traits.engine = "other"
        let other = EngineOffer(traits: traits, versions: [EngineVersion(name: "9", commit: "o9")], current: "o9")
        var plan = InstallPlan(game: newer, host: FakeScenario.hostPerson, engines: EngineChoices(device: .iPhone, offers: [fake, other]))
        #expect(plan.offers == [fake] && plan.hostEngine == fake && plan.choice().engine == nil)

        plan.engine = EnginePick(engine: "fake", commit: "c1")
        #expect(plan.choice().engine == EnginePick(engine: "fake", commit: "c1"))
        #expect(InstallPlan(game: newer, current: plan.choice(), engines: plan.engines) == plan)

        plan.version = newer.versions[0]
        #expect(plan.engine == nil && plan.hostEngine == other && plan.obstacle == nil)

        let blocked = EngineChoices(device: .iPhone, obstacles: ["fake": .engineNeedsNewerChip])
        #expect(InstallPlan(game: newer, host: FakeScenario.hostPerson, engines: blocked).obstacle == .engineNeedsNewerChip)
        plan = InstallPlan(game: newer, host: FakeScenario.hostPerson, engines: EngineChoices(device: .iPad, offers: [fake, other]))
        #expect(plan.hostEngine == nil && plan.obstacle == .noEngineForDevice)
    }

    @Test func eachEngineVersionIsListedOnceAndTheHostsOwnIsFollowed() throws {
        var game = lantern
        game.versions[1].engines = ["fake": [.mac], "other": [.mac]]
        let fake = EngineOffer(traits: FakeSamples.engine, versions: [EngineVersion(name: "1", commit: "c1"), EngineVersion(name: "2", commit: "c2"), EngineVersion(name: "3", commit: "c3")], current: "c2")
        var traits = FakeSamples.engine
        traits.engine = "other"
        traits.name = "Other"
        let other = EngineOffer(traits: traits, versions: [EngineVersion(name: "9", commit: "o9")], current: "o9")
        var plan = InstallPlan(game: game, host: FakeScenario.hostPerson, engines: EngineChoices(device: .mac, offers: [fake, other]))
        let rows: [EngineOption<EnginePick?>] = [
            EngineOption(name: "\(FakeSamples.engine.name) 3", choice: EnginePick(engine: "fake", commit: "c3")),
            EngineOption(name: "\(FakeSamples.engine.name) 2", choice: nil, tag: .host),
            EngineOption(name: "\(FakeSamples.engine.name) 1", choice: EnginePick(engine: "fake", commit: "c1")),
            EngineOption(name: "Other 9", choice: EnginePick(engine: "other"), tag: .host),
        ]
        #expect(plan.engineOptions == rows)

        let picks: [(stored: EnginePick, shown: EnginePick?)] = [(EnginePick(engine: "fake", commit: "c2"), nil), (EnginePick(engine: "other", commit: "o9"), EnginePick(engine: "other")), (EnginePick(engine: "fake", commit: "c1"), EnginePick(engine: "fake", commit: "c1"))]
        for (stored, shown) in picks {
            plan.engine = stored
            #expect(InstallPlan(game: game, current: plan.choice(), engines: plan.engines)?.engine == shown)
        }
    }

    @Test func addingFromAHostPreparesTheGameAndMarksItInTheLibrary() async throws {
        let services = try await TestWorld.services(.empty, deviceClass: .iPhone)
        let model = AddGameModel(services: services)
        await model.reload()
        let shelf = try #require(model.shelves.first)
        #expect(shelf.host.name == "Studio Mac")
        #expect(shelf.games.map(\.name) == ["Harbor Racers", "Lantern Valley"])

        model.searchText = " lantern "
        #expect(model.shown.map { $0.games.map(\.title) } == [[lantern.title]])
        #expect(model.sources(of: racers.title, first: shelf.host.id).count == 1)
        model.searchText = "sundial"
        #expect(model.isSearching && model.shown.isEmpty)
        model.searchText = " "
        #expect(!model.isSearching && model.shown == model.shelves)

        #expect(try await model.add(#require(model.sources(of: lantern.title, first: shelf.host.id).first).plan))
        #expect(await services.library.item(lantern.title)?.choice?.update == lantern.versions.last?.update)
        await model.reload()
        #expect(model.shelves.first?.games.map(\.name) == ["Harbor Racers", "Lantern Valley"])
        #expect(model.owned == [lantern.title])
        let installer = services.installer
        try await eventually { await installer.state(of: lantern.title).current != nil }
    }

    @Test func aPickedFileInstallsWithoutAnyBuildHost() async throws {
        let world = FakeWorld()
        let device = try await FakeDevice.make(world: world, person: FakeScenario.player, deviceClass: .iPhone, cloud: FakeSaveCloud(), hosts: [])
        var services = TestWorld.services(on: device)
        #expect(AddGameModel(services: services).fileEndings.isEmpty)
        services.gameFiles = FakeGameFiles(["lantern.game": lantern], in: world, client: device.client)
        let model = AddGameModel(services: services)
        #expect(model.fileEndings == ["game"])

        #expect(await !model.add([URL(filePath: "/notes.game")]))
        #expect(model.failure == Reason.gameFileUnknown.with(["file": "notes.game"]))
        #expect(await model.add([URL(filePath: "/lantern.game")]))
        #expect(model.failure == nil)
        try await eventually { await services.installer.state(of: lantern.title).current != nil }
        #expect(await services.library.item(lantern.title)?.choice?.host.isPickedFiles == true)
        await model.reload()
        #expect(model.shelves.isEmpty)
    }

    @Test func theDetailNamesTheVersionTheGameComesFrom() async throws {
        let model = GameDetailModel(title: lantern.title, services: try await TestWorld.services(.standard, deviceClass: .iPhone))
        await model.reload()
        #expect(model.game?.isInstalled == true)
        #expect(model.source?.release == .version(FakeSamples.lanternValley.versions.last!))
        #expect(model.game?.mainAction(now: nil) == .play)
    }

    @Test func theDetailNamesWhatIsInstalledWithoutAnyHost() async throws {
        let world = try await FakeScenario.standard()
        var choice = try #require(await world.device.library.choice(for: lantern.title))
        choice.dlc = [lantern.dlc[0].digest]
        choice.chosen = Date()
        try await world.device.library.choose(choice)
        try await world.device.installer.prepare(lantern.title, on: nil)
        await world.device.installer.waitUntilIdle(lantern.title)
        var services = TestWorld.services(on: world.device)
        services.buildClient = FakeBuildServiceClient(world: world.world, person: FakeScenario.player, hosts: [])

        choice.update = lantern.versions.first?.update
        choice.dlc = []
        choice.chosen = Date()
        try await world.device.library.choose(choice)
        let model = GameDetailModel(title: lantern.title, services: services)
        await model.reload()
        #expect(model.source?.release == .version(lantern.versions.last!))
        #expect(model.source?.addOns == [lantern.dlc[0].name.resolved()])
    }

    @Test func aBuildFromBeforeItsContentsWereKeptIsNamedByTheCatalogWhenThereIsOne() async throws {
        let world = try await FakeScenario.standard()
        await world.device.installer.forgetContents(of: lantern.title)
        let model = GameDetailModel(title: lantern.title, services: TestWorld.services(on: world.device))
        await model.reload()
        #expect(model.source?.release == .version(lantern.versions.last!))

        var services = TestWorld.services(on: world.device)
        services.buildClient = FakeBuildServiceClient(world: world.world, person: FakeScenario.player, hosts: [])
        let hostless = GameDetailModel(title: lantern.title, services: services)
        await hostless.reload()
        #expect(hostless.game?.isInstalled == true)
        #expect(hostless.source == nil)
    }

    @Test func onlyAFirstReleaseIsNamedSoWithoutTheVersionItsHostListed() {
        #expect(GameDetailModel.Source(BuildContents(update: "unlisted", version: nil, addOns: [])).release == nil)
        #expect(GameDetailModel.Source(BuildContents(update: nil, version: nil, addOns: [])).release == .original)
    }

    @Test func theDetailShowsTheHostsBannerWhenItArrives() async throws {
        let world = try await FakeScenario.standard()
        let model = GameDetailModel(title: lantern.title, services: TestWorld.services(on: world.device))
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await eventually { model.game?.banner != nil }
        let banner = try #require(model.game?.banner)
        #expect(try Data(contentsOf: banner) == FakeSamples.bannerArt(of: lantern))
    }

    @Test func aGamePlayedWithOthersShowsItsFriendsRoomsOnItsPage() async throws {
        let world = try await FakeScenario.preview()
        let model = GameDetailModel(title: lantern.title, services: TestWorld.services(on: world.device))
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await eventually { !model.friendRooms.isEmpty }
        #expect(model.playsTogether)
        let entry = try #require(model.friendRooms.first)
        #expect(entry.room.host == FakeScenario.friend)
        #expect(entry.isJoinable)
    }

    @Test func aGameNotOnThisDeviceOffersNoPlayTogether() async throws {
        let model = GameDetailModel(title: racers.title, services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await model.reload()
        #expect(!model.playsTogether)
        #expect(model.friendRooms.isEmpty)
    }

    @Test func aGameAHostOffersHasItsPageBeforeItIsInTheLibrary() async throws {
        let services = try await TestWorld.services(.empty, deviceClass: .iPhone)
        let model = GameDetailModel(title: lantern.title, services: services)
        await model.reload()
        let offer = try #require(model.offer)
        #expect(offer.host.name == "Studio Mac")
        #expect(model.game?.name == "Lantern Valley")
        #expect(model.game?.isInstalled == false)
        #expect(!model.isInLibrary)
        #expect(model.source?.release == .version(lantern.versions.last!))
        #expect(model.source?.addOns == lantern.dlc.map { $0.name.resolved() })

        #expect(await model.get(offer.sources[0].plan) == nil)
        #expect(model.offer == nil)
        #expect(model.isInLibrary)
        #expect(await services.library.item(lantern.title) != nil)
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await eventually { model.game?.install.preparation != nil || model.game?.isInstalled == true }
    }

    @Test func aGameNoHostOffersHasNoPage() async throws {
        let model = GameDetailModel(title: "0100ffff00000000", services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        await model.reload()
        #expect(model.isLoaded)
        #expect(model.game == nil)
        #expect(model.offer == nil)
        #expect(!model.isInLibrary)
    }

    @Test func aGameNotInTheLibraryShowsItsPlaysAndItsFriendsRoomsAsNotYetJoinable() async throws {
        let world = try await FakeScenario.preview()
        let services = TestWorld.services(on: world.device)
        #expect(await LibraryModel(services: services).remove(lantern.title) == nil)
        let model = GameDetailModel(title: lantern.title, services: services)
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await eventually { !model.friendRooms.isEmpty }
        #expect(model.offer != nil)
        #expect(model.game?.lastPlayed != nil)
        #expect(!model.playsTogether)
        let entry = try #require(model.friendRooms.first)
        #expect(entry.room.host == FakeScenario.friend)
        #expect(entry.unavailable?.code == Reason.notInstalled.code)
        #expect(!entry.isJoinable)
    }

    @Test func playTogetherOpensThePanelOnItsTogetherPage() async throws {
        let play = PlayModel(services: try await TestWorld.services(.standard, deviceClass: .iPhone))
        await play.playTogether(lantern.title)
        #expect(play.panel?.opening == .together)
        await play.play(lantern.title)
        #expect(play.panel?.opening == .choices)
    }

    @Test func rollingBackIsOfferedOnlyWhileANewVersionAwaitsItsFirstStart() async throws {
        let model = InstallOptionsModel(title: lantern.title, services: try await TestWorld.services(.standard, deviceClass: .iPhone))
        await model.load()
        #expect(!model.canRollBack)
    }

    @Test func aBuildInProgressShowsInDownloadsAndCanBeCancelled() async throws {
        let services = try await TestWorld.services(.preview, deviceClass: .iPhone)
        let downloads = DownloadsModel(services: services)
        await downloads.reload()
        let task = try #require(downloads.tasks.first)
        #expect(downloads.tasks.map(\.name) == ["Harbor Racers"])
        #expect(task.hostName == "Studio Mac")
        #expect(downloads.isActive)

        let detail = GameDetailModel(title: racers.title, services: services)
        await detail.reload()
        #expect(detail.game?.mainAction(now: nil) == .stop(isStoppable: true))
        await LibraryModel(services: services).stopPreparing(racers.title)
        await downloads.reload()
        #expect(downloads.tasks.isEmpty)
    }

    @Test func choosingAnotherVersionIsSavedAtOnceAndWaitsForUpdate() async throws {
        let phone = try await FakeScenario.standard().device
        let services = TestWorld.services(on: phone)
        let model = InstallOptionsModel(title: lantern.title, services: services)
        await model.load()
        #expect(model.update == nil)
        let installed = try #require(model.install?.current?.request)
        await phone.installer.firstLaunchEnded(lantern.title, request: installed, playable: true)
        var plan = try #require(model.plan)
        plan.version = lantern.versions.first
        await model.choose(plan)
        #expect(model.failure == nil)
        #expect(await services.library.item(lantern.title)?.choice?.update == nil)
        await model.load()
        #expect(model.update != nil)
        #expect(model.install?.preparation == nil)
        #expect(model.install?.current?.request == installed)

        plan.version = lantern.versions.last
        await model.choose(plan)
        await model.load()
        #expect(model.update == nil)

        plan.version = lantern.versions.first
        await model.choose(plan)
        await model.updateGame()
        #expect(model.failure == nil)
        await phone.installer.waitUntilIdle(lantern.title)
        await model.load()
        #expect(model.install?.current?.request != installed)
        #expect(model.update == nil)

        #expect(model.canRollBack)
        await model.rollBack()
        #expect(model.failure == nil)
        await model.load()
        #expect(model.install?.current?.request == installed)
        #expect(model.plan?.version == lantern.versions.last)
        #expect(model.update == nil)
    }

    @Test func aModThatReplacesFilesNeedsNoUpdateAndOneThatChangesCodeDoes() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .iPhone)
        let files = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: files) }
        try Data("night textures".utf8).write(to: files.appending(path: "night.pak"))
        try Data("patch: faster boats".utf8).write(to: files.appending(path: "boats.ips"))
        let textures = try #require(try await services.workshop.add(from: files.appending(path: "night.pak"), to: lantern.title).first)
        let patch = try #require(try await services.workshop.add(from: files.appending(path: "boats.ips"), to: lantern.title).first)
        let model = InstallOptionsModel(title: lantern.title, services: services)
        await model.load()
        await model.mods.reload()
        let night = try #require(model.mods.items.first { $0.entry.id == textures.id })
        let boats = try #require(model.mods.items.first { $0.entry.id == patch.id })
        let saved = { await services.library.choice(for: lantern.title)?.mods.map(\.entry) }

        await model.mods.setEnabled(true, night)
        await model.load()
        #expect(model.mods.failure == nil)
        #expect(await saved() == [textures.id])
        #expect(model.update == nil)

        await model.mods.setEnabled(true, boats)
        await model.load()
        #expect(await saved() == [textures.id, patch.id])
        #expect(model.update != nil)
        #expect(model.update?.estimate == nil)
        #expect(model.install?.preparation == nil)

        var plan = try #require(model.plan)
        plan.version = lantern.versions.first
        await model.choose(plan)
        #expect(await saved() == [textures.id, patch.id])

        await model.mods.setEnabled(false, boats)
        plan.version = lantern.versions.last
        await model.choose(plan)
        await model.load()
        #expect(model.update == nil)
    }

    @Test func aGameFromAFolderCanMoveToAHostThatOffersTheSameGame() async throws {
        let world = FakeWorld()
        var folderCatalog = FakeSamples.catalog()
        folderCatalog.engines[0].versions = [EngineVersion(name: "folder", commit: "folder01")]
        folderCatalog.engines[0].current = "folder01"
        let folder = FakeBuildHost(id: "build-folder:shelf", name: "shelf", world: world, catalog: folderCatalog, origin: .buildFolder(name: "shelf", bytes: 1_000))
        let studio = FakeBuildHost(id: FakeScenario.hostPerson, name: "Studio Mac", world: world, catalog: FakeSamples.catalog())
        await world.befriend(FakeScenario.player, FakeScenario.hostPerson)
        try await studio.publish(to: [FakeScenario.player])
        try await folder.publish(to: [FakeScenario.player])
        let phone = try await FakeDevice.make(world: world, person: FakeScenario.player, cloud: FakeSaveCloud(), hosts: [folder, studio])
        try await phone.library.add(lantern, from: folder.id)
        try await phone.library.choose(PlayChoice(title: lantern.title, host: folder.id, base: lantern.base, update: nil, chosen: Date()))
        try await phone.installer.prepare(lantern.title, on: nil)
        await phone.installer.waitUntilIdle(lantern.title)
        #expect(await phone.installer.state(of: lantern.title).current?.artifact.engineCommit == "folder01")

        let model = InstallOptionsModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.load()
        #expect(model.source?.name == "shelf")
        let other = try #require(model.otherSources.first)
        #expect(model.otherSources.count == 1 && other.host.name == "Studio Mac")
        #expect(other.plan.choice().update == nil)

        await model.use(other)
        #expect(model.failure == nil)
        #expect(await phone.library.choice(for: lantern.title)?.host == studio.id)
        try await eventually { await phone.installer.state(of: lantern.title).current?.artifact.engineCommit == "0123abcd" }
        await model.load()
        #expect(model.source?.name == "Studio Mac")
        #expect(model.otherSources.map(\.host.name) == ["shelf"])
        #expect(model.install?.awaitingFirstLaunch == true)
    }

    @Test func aGameStaysWhenItsBuildFolderIsRemovedAndCanMoveToAnotherHost() async throws {
        let world = FakeWorld()
        let folder = FakeBuildHost(id: "build-folder:shelf", name: "shelf", world: world, catalog: FakeSamples.catalog(), origin: .buildFolder(name: "shelf", bytes: 1_000))
        let studio = FakeBuildHost(id: FakeScenario.hostPerson, name: "Studio Mac", world: world, catalog: FakeSamples.catalog())
        await world.befriend(FakeScenario.player, FakeScenario.hostPerson)
        try await studio.publish(to: [FakeScenario.player])
        try await folder.publish(to: [FakeScenario.player])
        let phone = try await FakeDevice.make(world: world, person: FakeScenario.player, cloud: FakeSaveCloud(), hosts: [folder, studio])
        try await phone.library.add(lantern, from: folder.id)
        try await phone.library.choose(PlayChoice(title: lantern.title, host: folder.id, base: lantern.base, update: nil, chosen: Date()))
        try await phone.installer.prepare(lantern.title, on: nil)
        await phone.installer.waitUntilIdle(lantern.title)

        try await phone.client.removeBuildFolder(folder.id)
        #expect(await phone.installer.state(of: lantern.title).current != nil)
        let model = InstallOptionsModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.load()
        #expect(model.source == nil)
        let other = try #require(model.otherSources.first)
        #expect(other.host.name == "Studio Mac")
        await model.use(other)
        #expect(model.failure == nil)
        #expect(await phone.library.choice(for: lantern.title)?.host == studio.id)
    }

    @Test func anotherHostIsListedWithItsVersionAndAnOlderOneCantTakeOver() async throws {
        let (phone, other) = try await phoneWithOtherHost(versions: [lantern.versions[0]], dlc: [])
        try await phone.library.choose(PlayChoice(title: lantern.title, host: FakeScenario.hostPerson, base: lantern.base, update: lantern.versions.last?.update, chosen: Date()))
        let model = InstallOptionsModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.load()
        let source = try #require(model.otherSources.first)
        #expect(model.otherSources.count == 1 && source.host.id == other)
        #expect(source.version == lantern.versions[0])
        #expect(source.blocker == .olderVersion)
        await model.use(source)
        #expect(await phone.library.choice(for: lantern.title)?.host == FakeScenario.hostPerson)
    }

    @Test func aGameMovesToAHostWithANewerVersionAndKeepsItsNumber() async throws {
        let (phone, other) = try await phoneWithOtherHost(versions: [lantern.versions[1]], dlc: [])
        try await phone.library.choose(PlayChoice(title: lantern.title, host: FakeScenario.hostPerson, base: lantern.base, update: nil, chosen: Date()))
        let model = InstallOptionsModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.load()
        let source = try #require(model.otherSources.first)
        #expect(source.version == lantern.versions[1])
        #expect(source.blocker == nil)
        await model.use(source)
        #expect(model.failure == nil)
        let choice = try #require(await phone.library.choice(for: lantern.title))
        #expect(choice.host == other)
        #expect(choice.update == lantern.versions[1].update)
        #expect(choice.versionNumber == lantern.versions[1].number)
    }

    @Test func aHostWithoutTheGamesAddOnsCantTakeOver() async throws {
        let (phone, _) = try await phoneWithOtherHost(versions: lantern.versions, dlc: [])
        try await phone.library.choose(PlayChoice(title: lantern.title, host: FakeScenario.hostPerson, base: lantern.base, update: nil, dlc: lantern.dlc.map(\.digest), chosen: Date()))
        let model = InstallOptionsModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.load()
        #expect(model.otherSources.map(\.blocker) == [.missingAddOns])
    }

    @Test func aVersionNoCatalogListsIsComparedByItsRecordedNumber() async throws {
        let (phone, _) = try await phoneWithOtherHost(versions: [lantern.versions[1]], dlc: [])
        let gone = FakeDigest.of("lantern-valley 1.1.0")
        try await phone.library.choose(PlayChoice(title: lantern.title, host: FakeScenario.hostPerson, base: lantern.base, update: gone, chosen: Date()))
        let model = InstallOptionsModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.load()
        #expect(model.otherSources.map(\.blocker) == [.unknownVersion])

        try await phone.library.choose(PlayChoice(title: lantern.title, host: FakeScenario.hostPerson, base: lantern.base, update: gone, versionNumber: 65_536, chosen: Date()))
        await model.load()
        #expect(model.otherSources.map(\.blocker) == [nil])
        try await phone.library.choose(PlayChoice(title: lantern.title, host: FakeScenario.hostPerson, base: lantern.base, update: gone, versionNumber: 196_608, chosen: Date()))
        await model.load()
        #expect(model.otherSources.map(\.blocker) == [.olderVersion])
    }

    @Test func aGameOnSeveralHostsIsOfferedOnceUnderTheNewestWithTheOthersBeside() async throws {
        let (phone, other) = try await phoneWithOtherHost(versions: [lantern.versions[0]], dlc: [], adding: false)
        let library = LibraryModel(services: TestWorld.services(on: phone))
        await library.reload()
        let offers = library.offers.filter { $0.id == lantern.title }
        #expect(offers.count == 1)
        #expect(offers.first?.host.id == FakeScenario.hostPerson)
        #expect(offers.first?.otherHosts.map(\.id) == [other])
        #expect(library.shelves.map(\.host.id) == [FakeScenario.hostPerson])

        let picked = try #require(offers.first?.sources.last)
        #expect(await library.get(picked.plan) == nil)
        #expect(await phone.library.choice(for: lantern.title)?.host == other)
        #expect(await phone.library.choice(for: lantern.title)?.versionNumber == lantern.versions[0].number)

        let add = AddGameModel(services: TestWorld.services(on: phone))
        await add.reload()
        #expect(add.shelves.map { $0.games.map(\.title) } == [[lantern.title], [racers.title, lantern.title]])
        #expect(add.owned.contains(lantern.title))
        #expect(add.sources(of: lantern.title, first: other).map(\.id) == [other, FakeScenario.hostPerson])
    }

    @Test func aHostThatCantBuildItsGamesYetShowsThemWithTheReason() async throws {
        let world = FakeWorld()
        var catalog = FakeSamples.catalog(of: [])
        catalog.waiting = [WaitingGame(name: "Lantern", reason: .consoleKeysNeeded), WaitingGame(name: "Boats", reason: .consoleKeysNeeded), WaitingGame(name: "Racers", reason: .gameFileNotRead)]
        let host = FakeBuildHost(id: FakeScenario.hostPerson, name: "Studio Mac", world: world, catalog: catalog)
        await world.befriend(FakeScenario.player, host.id)
        try await host.publish(to: [FakeScenario.player])
        let phone = try await FakeDevice.make(world: world, person: FakeScenario.player, cloud: FakeSaveCloud(), hosts: [host])

        let library = LibraryModel(services: TestWorld.services(on: phone))
        await library.reload()
        #expect(!library.isEmpty)
        #expect(library.waiting.map(\.names) == [["Boats", "Lantern"], ["Racers"]])
        #expect(library.waiting.map(\.reason) == [.consoleKeysNeeded, .gameFileNotRead])
        #expect(library.waiting.map(\.needsOwner) == [true, false])
        #expect(library.waiting.allSatisfy { !$0.isHere })

        let add = AddGameModel(services: TestWorld.services(on: phone))
        await add.reload()
        #expect(add.shelves.first?.waiting == library.waiting)
        add.searchText = "boat"
        #expect(add.shown.first?.waiting.map(\.names) == [["Boats"]])
    }

    private func phoneWithOtherHost(versions: [HostGame.Version], dlc: [HostGame.Content], adding: Bool = true) async throws -> (FakeDevice, PersonRef) {
        let world = FakeWorld()
        var narrow = lantern
        narrow.versions = versions
        narrow.dlc = dlc
        var catalog = FakeSamples.catalog()
        catalog.games = [narrow]
        let other = FakeBuildHost(id: "other-host", name: "Other Mac", world: world, catalog: catalog)
        let studio = FakeBuildHost(id: FakeScenario.hostPerson, name: "Studio Mac", world: world, catalog: FakeSamples.catalog())
        for host in [FakeScenario.hostPerson, other.id] { await world.befriend(FakeScenario.player, host) }
        try await studio.publish(to: [FakeScenario.player])
        try await other.publish(to: [FakeScenario.player])
        let phone = try await FakeDevice.make(world: world, person: FakeScenario.player, cloud: FakeSaveCloud(), hosts: [studio, other])
        if adding { try await phone.library.add(lantern, from: studio.id) }
        return (phone, other.id)
    }

    @Test func aGamesStorageIsSplitIntoItsPartsAndEachPartCanBeFreed() async throws {
        let world = try await FakeScenario.standard()
        let phone = world.device
        let model = InstallOptionsModel(title: lantern.title, services: TestWorld.services(on: phone))
        await model.load()
        let installed = try #require(model.storage)
        #expect(installed.game > 0)
        #expect(installed.previousVersion == nil && installed.caches == nil)
        #expect(installed.total == installed.game)

        await phone.engine.setCacheBytes(9_000, of: lantern.title)
        await model.load()
        #expect(model.storage?.caches?.bytes == 9_000)
        #expect(model.storage?.total == installed.game + 9_000)
        await model.clearCaches()
        #expect(model.failure == nil)
        #expect(model.storage?.caches == nil)
        #expect(model.storage?.game == installed.game)

        let first = try await phone.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        await phone.engine.session(first)?.end(.exited)
        await phone.sessions.waitUntilSettled(first)
        let old = try #require(await phone.installer.state(of: lantern.title).current?.request)
        var choice = try #require(await phone.library.choice(for: lantern.title))
        choice.dlc = [lantern.dlc[0].digest]
        choice.chosen = Date()
        try await phone.library.choose(choice)
        try await phone.installer.prepare(lantern.title, on: nil)
        try await eventually { await phone.installer.state(of: lantern.title).current?.request != old }
        await model.load()
        let updated = try #require(model.storage)
        let previous = try #require(updated.previousVersion)
        #expect(previous.bytes > 0)
        #expect(model.canRollBack)
        #expect(updated.total == updated.game + previous.bytes)

        await model.removePreviousVersion()
        #expect(model.failure == nil)
        #expect(model.storage?.previousVersion == nil)
        #expect(model.install?.fallback == nil && !model.canRollBack)
        #expect(model.install?.current != nil)
    }

    @Test func cachesStayWhileTheGameRuns() async throws {
        let world = try await FakeScenario.standard()
        let phone = world.device
        let model = InstallOptionsModel(title: lantern.title, services: TestWorld.services(on: phone))
        await phone.engine.setCacheBytes(9_000, of: lantern.title)
        await model.load()
        let id = try await phone.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        await model.clearCaches()
        #expect(model.failure?.code == Reason.busy.code)
        #expect(model.storage?.caches?.bytes == 9_000)
        await phone.engine.session(id)?.end(.exited)
        await phone.sessions.waitUntilSettled(id)
        await model.clearCaches()
        #expect(model.failure == nil)
        #expect(model.storage?.caches == nil)
    }
}
