import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct BuildHostsModelTests {
    struct Rig {
        let app: AppModel
        let fake: FakeBurrow
        let model: BuildHostsModel
    }

    func rig(hosts: [BurrowCore.PersonID] = [], fake: FakeBurrow? = nil, thisMac: FakeThisMacHost? = nil, extraHosts: [FakeBuildHost] = []) async throws -> Rig {
        let fake = fake ?? FakeBurrow(.fresh("Player"))
        var services = TestWorld.services(on: try await FakeScenario.preview(deviceClass: .mac).device, burrow: .ready(fake.burrow))
        let world = FakeWorld()
        let known = hosts.map { FakeBuildHost(id: PotooInterface.PersonID($0.description), name: "Studio Mac", world: world, catalog: FakeSamples.catalog()) }
        services.buildClient = FakeBuildServiceClient(world: world, person: "player", hosts: known + extraHosts)
        services.thisMac = thisMac
        let app = AppModel(services: services)
        return Rig(app: app, fake: fake, model: app.buildHosts(on: fake.burrow))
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

    @Test func exportedBuildFoldersAreListedApartAndCanBeRemoved() async throws {
        let world = FakeWorld()
        let friend = FakeBuildHost(id: FakeScenario.hostPerson, name: "Studio Mac", world: world, catalog: FakeSamples.catalog())
        let folder = FakeBuildHost(id: "build-folder:test", name: "Test builds", world: world, catalog: FakeSamples.catalog(), origin: .buildFolder(name: "test", bytes: 2_000))
        let device = try await FakeDevice.make(world: world, person: FakeScenario.player, cloud: FakeSaveCloud(), hosts: [friend, folder])
        let app = AppModel(services: TestWorld.services(on: device))
        let model = app.buildHosts(on: try #require(app.identity.burrow))
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await waitUntil { !model.hosts.isEmpty }
        #expect(model.hosts.map(\.name) == ["Studio Mac"])
        #expect(model.folders.map(\.name) == ["Test builds"])

        await model.removeFolder(folder.id)
        #expect(model.folderFailure == nil)
        #expect(model.folders.isEmpty)
        #expect(model.hosts.map(\.name) == ["Studio Mac"])
        #expect(await device.client.hosts().count == 1)

        await model.removeFolder(friend.id)
        #expect(model.folderFailure?.code == Reason.unknownHost.code)
    }

    @Test func theHostsYouUseAreFriendsThatBuildForYouAndNotThisMacsOwn() async throws {
        let fake = FakeBurrow(.fresh("Player"))
        let studio = try await friend(fake, HostProfile.marked(Profile(name: "Studio Mac")))
        let own = FakeBuildHost(id: "fake-host", name: "Fake build host", world: FakeWorld(), catalog: FakeSamples.catalog())
        let rig = try await rig(hosts: [studio], fake: fake, thisMac: FakeThisMacHost(), extraHosts: [own])
        let following = Task { await rig.model.follow() }
        defer { following.cancel() }
        try await waitUntil { rig.model.hosts.count == 2 }
        let mac = try #require(rig.model.thisMac)
        await mac.turnOn()
        try await waitUntil { rig.model.thisMacEntry != nil }
        #expect(rig.model.thisMacEntry?.host.name == "Fake build host")
        #expect(rig.model.used.map(\.host.name) == ["Studio Mac"])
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
        try await waitUntil { rig.model.used.map(\.host.name) == ["Studio Mac"] }
        #expect(fake.burrow.conversations.list.items.contains { $0.id == .pair(studio) })

        await rig.model.remove(PotooInterface.PersonID(studio.description))
        #expect(rig.model.failure == nil)
        #expect(fake.burrow.friends.directory.person(studio)?.relation != .friend)
        #expect(rig.model.used.isEmpty)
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
