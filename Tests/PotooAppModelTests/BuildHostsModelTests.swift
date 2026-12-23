import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestWorld
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct BuildHostsModelTests {
    struct Rig {
        let app: AppModel
        let fake: FakeBurrow
        let model: BuildHostsModel
        let services: AppServices
        let world: FakeWorld
    }

    func rig(hosts: [BurrowCore.PersonID] = [], fake: FakeBurrow? = nil, thisMac: FakeThisMacHost? = nil, world: FakeWorld = FakeWorld(), extraHosts: [FakeBuildHost] = []) async throws -> Rig {
        let fake = fake ?? FakeBurrow(.fresh("Player"))
        var services = TestWorld.services(on: try await FakeScenario.preview(deviceClass: .mac).device, burrow: .ready(fake.burrow))
        let known = hosts.map { FakeBuildHost(id: PotooInterface.PersonID($0.description), name: "Studio Mac", world: world, catalog: FakeSamples.catalog()) }
        services.buildClient = FakeBuildServiceClient(world: world, person: "player", hosts: known + extraHosts)
        services.thisMac = thisMac
        let app = AppModel(services: services)
        return Rig(app: app, fake: fake, model: app.buildHosts(on: fake.burrow), services: services, world: world)
    }

    func friend(_ fake: FakeBurrow, _ profile: Profile) async throws -> BurrowCore.PersonID {
        let person = fake.requestFriendship(from: profile)
        try await fake.burrow.friends.accept(person)
        return person
    }

    func stranger(_ fake: FakeBurrow, _ profile: Profile) async throws -> BurrowCore.PersonID {
        let person = try await friend(fake, profile)
        try await fake.burrow.friends.remove(person)
        return person
    }

    func code(of person: BurrowCore.PersonID) -> String {
        FakeBurrow.friendCode(of: person).description
    }

    @Test func aHostOnThisMacNeverSaysOfflineWhileItIsOn() {
        let host = BuildHost(id: PotooInterface.PersonID("host-1"), name: "Oria build host", status: nil)
        let card = HostCard(person: "host-1", friendCode: "AAAA-BBBB-CCCC-DDDD", name: "Oria build host")
        #expect(HostEntry(host: host, thisMac: .on(card: card)).state == .connecting)
        #expect(HostEntry(host: host, thisMac: .on(card: card)).isThisMac)
        #expect(HostEntry(host: host, thisMac: .off).state == .offline)
        #expect(HostEntry(host: host, thisMac: nil).state == .offline)
        #expect(HostEntry(host: BuildHost(id: PotooInterface.PersonID("host-2"), name: "Friend's", status: nil), thisMac: .on(card: card)).state == .offline)
    }

    @Test func aHostSaysWhatItIsBuildingAndWhatWaits() {
        let ready = HostStatus(engine: EngineID("nxnative"), engineCommit: "abc", targets: [], freeBytes: 1)
        var busy = ready
        busy.queued = 2
        #expect(HostEntry(host: BuildHost(id: PotooInterface.PersonID("h"), name: "H", status: ready), thisMac: nil).state == .ready)
        #expect(HostEntry(host: BuildHost(id: PotooInterface.PersonID("h"), name: "H", status: busy), thisMac: nil).state == .working(running: 0, waiting: 2))
        busy.paused = .hostPlaying
        #expect(HostEntry(host: BuildHost(id: PotooInterface.PersonID("h"), name: "H", status: busy), thisMac: nil).state == .paused(waiting: 2))
    }

    @Test func exportedBuildFoldersAreSourcesWithTheirSizeAndRemovingOneDeletesIt() async throws {
        let world = FakeWorld()
        let friend = FakeBuildHost(id: FakeScenario.hostPerson, name: "Studio Mac", world: world, catalog: FakeSamples.catalog())
        let folder = FakeBuildHost(id: "build-folder:test", name: "Test builds", world: world, catalog: FakeSamples.catalog(), origin: .buildFolder(name: "test", bytes: 2_000))
        let device = try await FakeDevice.make(world: world, person: FakeScenario.player, cloud: FakeSaveCloud(), hosts: [friend, folder])
        let app = AppModel(services: TestWorld.services(on: device))
        let model = app.buildHosts(on: try #require(app.identity.burrow))
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await eventually { !model.folders.isEmpty }
        let source = try #require(model.sources.first { $0.id == folder.id })
        #expect(source.kind == .folder(name: "test", bytes: 2_000))
        #expect(source.name == "Test builds")

        let removal = await model.removal(of: source)
        #expect(removal.moves.isEmpty)
        await model.remove(removal, moving: false)
        #expect(model.problem == nil)
        #expect(!model.sources.contains { $0.id == folder.id })
        #expect(model.hosts.map(\.name) == ["Studio Mac"])
        #expect(await device.client.hosts().count == 1)
    }

    @Test func thisMacsOwnHostIsTheFirstSourceAndFriendsHostsFollow() async throws {
        let fake = FakeBurrow(.fresh("Player"))
        let studio = try await friend(fake, HostProfile.marked(Profile(name: "Studio Mac")))
        let world = FakeWorld()
        let own = FakeBuildHost(id: "fake-host", name: "Fake build host", world: world, catalog: FakeSamples.catalog())
        let rig = try await rig(hosts: [studio], fake: fake, thisMac: FakeThisMacHost(), world: world, extraHosts: [own])
        let following = Task { await rig.model.follow() }
        defer { following.cancel() }
        try await eventually { rig.model.hosts.count == 2 }
        let mac = try #require(rig.model.thisMac)
        await mac.turnOn()
        try await eventually { rig.model.thisMacEntry != nil }
        #expect(rig.model.sources.map(\.name) == ["Fake build host", "Studio Mac"])
        guard case .thisMac = rig.model.sources.first?.kind else {
            Issue.record("this Mac's host isn't first")
            return
        }
        #expect(rig.model.sources.dropFirst().allSatisfy { if case .host = $0.kind { true } else { false } })
    }

    @Test func aSourceCountsItsGamesAndRemovingItMovesThemToAnotherSourceThatHasThem() async throws {
        let fake = FakeBurrow(.fresh("Player"))
        let studio = try await friend(fake, HostProfile.marked(Profile(name: "Studio Mac")))
        let world = FakeWorld()
        let folder = FakeBuildHost(id: "build-folder:shelf", name: "shelf", world: world, catalog: FakeSamples.catalog(), origin: .buildFolder(name: "shelf", bytes: 1_000))
        let rig = try await rig(hosts: [studio], fake: fake, world: world, extraHosts: [folder])
        let studioID = PotooInterface.PersonID(studio.description)
        let lantern = FakeSamples.lanternValley
        try await folder.publish(to: ["player"])
        try await FakeBuildHost(id: studioID, name: "Studio Mac", world: world, catalog: FakeSamples.catalog()).publish(to: ["player"])
        try await rig.services.library.add(lantern, from: folder.id)
        try await rig.services.library.choose(PlayChoice(title: lantern.title, host: folder.id, base: lantern.base, update: nil, chosen: Date()))
        let following = Task { await rig.model.follow() }
        defer { following.cancel() }
        try await eventually { rig.model.sources.first { $0.id == folder.id }?.games.map(\.title) == [lantern.title] }
        #expect(rig.model.sources.first { $0.id == studioID }?.games.contains { $0.title == lantern.title } == false)

        let source = try #require(rig.model.sources.first { $0.id == folder.id })
        let removal = await rig.model.removal(of: source)
        #expect(removal.moves.map(\.host) == [studioID])
        await rig.model.remove(removal, moving: true)
        #expect(rig.model.problem == nil)
        #expect(await rig.services.library.choice(for: lantern.title)?.host == studioID)
        #expect(!rig.model.sources.contains { $0.id == folder.id })
        #expect(rig.model.sources.first { $0.id == studioID }?.games.contains { $0.title == lantern.title } == true)
    }

    @Test func removingASourceWithoutMovingLeavesItsGamesWhereTheyAre() async throws {
        let world = FakeWorld()
        let folder = FakeBuildHost(id: "build-folder:shelf", name: "shelf", world: world, catalog: FakeSamples.catalog(), origin: .buildFolder(name: "shelf", bytes: 1_000))
        let rig = try await rig(world: world, extraHosts: [folder])
        let lantern = FakeSamples.lanternValley
        try await folder.publish(to: ["player"])
        try await rig.services.library.add(lantern, from: folder.id)
        try await rig.services.library.choose(PlayChoice(title: lantern.title, host: folder.id, base: lantern.base, update: nil, chosen: Date()))
        let following = Task { await rig.model.follow() }
        defer { following.cancel() }
        try await eventually { rig.model.sources.first { $0.id == folder.id }?.games.count == 1 }

        let removal = await rig.model.removal(of: try #require(rig.model.sources.first { $0.id == folder.id }))
        #expect(removal.moves.isEmpty)
        await rig.model.remove(removal, moving: false)
        #expect(rig.model.problem == nil)
        #expect(rig.model.sources.isEmpty)
        #expect(await rig.services.library.item(lantern.title) != nil)
        #expect(await rig.services.library.choice(for: lantern.title)?.host == folder.id)
    }

    @Test func aHostStillAskedForIsASourceAndRemovingItWithdrawsTheRequest() async throws {
        let rig = try await rig()
        let studio = try await stranger(rig.fake, HostProfile.marked(Profile(name: "Studio Mac")))
        let found = try #require(await rig.model.lookUp(code: code(of: studio)))
        #expect(await rig.model.send(found) != nil)
        let source = try #require(rig.model.sources.first)
        #expect(source.kind == .asked)
        #expect(source.name == "Studio Mac")

        await rig.model.remove(await rig.model.removal(of: source), moving: false)
        #expect(rig.model.failure == nil)
        #expect(rig.model.waiting.isEmpty)
        #expect(rig.model.sources.isEmpty)
    }

    @Test func aCodeFindsAHostThatIsNotYetUsedAndAskingWaitsForItsOwner() async throws {
        let rig = try await rig()
        let studio = try await stranger(rig.fake, HostProfile.marked(Profile(name: "Studio Mac")))
        let found = try #require(await rig.model.lookUp(code: code(of: studio)))
        #expect(found.standing == .new)
        #expect(found.name == "Studio Mac")
        #expect(await rig.model.send(found)?.standing == .asked)
        #expect(rig.model.failure == nil)
        #expect(rig.model.waiting.map(\.id) == [studio])

        let again = try #require(await rig.model.lookUp(code: code(of: studio)))
        #expect(again.standing == .asked)
        #expect(await rig.model.send(again) == nil)
        #expect(rig.model.waiting.count == 1)
    }

    @Test func aHostThatWasAskedForStaysOutOfTheFriendsList() async throws {
        let rig = try await rig()
        let studio = try await stranger(rig.fake, HostProfile.marked(Profile(name: "Studio Mac")))
        let found = try #require(await rig.model.lookUp(code: code(of: studio)))
        #expect(await rig.model.send(found) != nil)
        let friends = rig.app.friends(on: rig.fake.burrow)
        #expect(friends.sentRequests.isEmpty)
        #expect(!friends.people.contains { $0.id == studio })
        #expect(rig.fake.burrow.friends.directory.sentRequests.contains { $0.id == studio })
    }

    @Test func aCodeOfSomeoneWhoIsNoBuildHostIsNotSent() async throws {
        let rig = try await rig()
        let mira = try await stranger(rig.fake, Profile(name: "Mira"))
        let found = try #require(await rig.model.lookUp(code: code(of: mira)))
        #expect(found.standing == .notAHost)
        #expect(await rig.model.send(found) == nil)
        #expect(rig.fake.burrow.friends.directory.sentRequests.isEmpty)
    }

    @Test func aHostAlreadyUsedIsSaidToBeAdded() async throws {
        let rig = try await rig()
        let studio = try await friend(rig.fake, HostProfile.marked(Profile(name: "Studio Mac")))
        let found = try #require(await rig.model.lookUp(code: code(of: studio)))
        #expect(found.standing == .added)
        #expect(await rig.model.send(found) == nil)
    }

    @Test func textThatIsNoFriendCodeFails() async throws {
        let rig = try await rig()
        #expect(await rig.model.lookUp(code: "hello") == nil)
        #expect(rig.model.failure == .invalid)
    }

    @Test func aCodeNobodyHasFails() async throws {
        let rig = try await rig()
        let nobody = try await FakeBurrow(.fresh("Nobody")).burrow.friends.friendCode()
        #expect(await rig.model.lookUp(code: nobody.description) == nil)
        #expect(rig.model.failure == .notFound)
    }

    @Test func aHostIsRenamedOnThisDeviceAndGoesBackToItsOwnName() async throws {
        let fake = FakeBurrow(.fresh("Player"))
        let studio = try await friend(fake, HostProfile.marked(Profile(name: "Studio Mac")))
        let rig = try await rig(hosts: [studio], fake: fake)
        let id = PotooInterface.PersonID(studio.description)
        await rig.model.rename(id, to: "  Den Mac ")
        #expect(fake.burrow.friends.directory.person(studio)?.displayName == "Den Mac")
        await rig.model.rename(id, to: "Studio Mac")
        #expect(fake.burrow.friends.directory.person(studio)?.nickname == nil)
        await rig.model.rename(id, to: "Den Mac")
        await rig.model.rename(id, to: "   ")
        #expect(fake.burrow.friends.directory.person(studio)?.displayName == "Studio Mac")
        #expect(rig.model.failure == nil)
    }

    @Test func removingAHostStopsItBuildingAndHidesItsChat() async throws {
        let fake = FakeBurrow(.fresh("Player"))
        let studio = try await friend(fake, HostProfile.marked(Profile(name: "Studio Mac")))
        fake.receive(.text("catalog"), from: studio)
        let rig = try await rig(hosts: [studio], fake: fake)
        let following = Task { await rig.model.follow() }
        defer { following.cancel() }
        try await eventually { rig.model.sources.map(\.name) == ["Studio Mac"] }
        #expect(fake.burrow.conversations.list.items.contains { $0.id == .pair(studio) })

        await rig.model.remove(await rig.model.removal(of: rig.model.sources[0]), moving: false)
        #expect(rig.model.failure == nil)
        #expect(fake.burrow.friends.directory.person(studio)?.relation != .friend)
        #expect(rig.model.sources.isEmpty)
        #expect(!fake.burrow.conversations.list.items.contains { $0.id == .pair(studio) })
    }

    @Test func aHostMarksItsOwnProfileAndKeepsItsName() async throws {
        let fake = FakeBurrow(.fresh("Studio Mac"))
        #expect(!HostProfile.isHost(await fake.burrow.identity.myProfile()))
        try await HostProfile.mark(fake.burrow)
        try await HostProfile.mark(fake.burrow)
        let profile = await fake.burrow.identity.myProfile()
        #expect(HostProfile.isHost(profile))
        #expect(profile.name == "Studio Mac")
    }
}
