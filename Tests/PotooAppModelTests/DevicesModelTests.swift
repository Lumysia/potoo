import Foundation
import Observation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct DevicesModelTests {
    @Test func aScannedCodeAddsADeviceAfterTheWordsMatch() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        let model = app.devices(on: try #require(app.identity.burrow))
        let before = model.devices.count
        let payload = LinkPayload.text(qr: Data([1, 2, 3, 4]), shortCode: "K7Q2-9F3M")
        let adding = Task { await model.add(link: payload) }
        try await waitUntil {
            if case .compare = model.adding { true } else { false }
        }
        await model.confirmWords(match: true)
        await adding.value
        #expect(model.failure == nil)
        if case .added = model.adding {} else { Issue.record("Expected the device to be added, got \(String(describing: model.adding))") }
        try await waitUntil { model.devices.count == before + 1 }
    }

    @Test func theWordsStayOnScreenWhileWaitingForTheNewDevice() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        let model = app.devices(on: try #require(app.identity.burrow))
        let payload = LinkPayload.text(qr: Data([1, 2, 3, 4]), shortCode: "K7Q2-9F3M")
        let seen = Seen<Bool>()
        let watching = Task {
            for await state in Observations({ model.adding }) {
                if case .compare(_, let confirmed) = state { seen.add(confirmed) }
            }
        }
        let adding = Task { await model.add(link: payload) }
        try await waitUntil { seen.values == [false] }
        await model.confirmWords(match: true)
        await adding.value
        watching.cancel()
        #expect(seen.values == [false, true])
    }

    @Test func somethingElseScannedIsRefused() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        let model = app.devices(on: try #require(app.identity.burrow))
        await model.add(link: "https://example.com")
        #expect(model.failure == .invalid)
        #expect(LinkPayload.code(from: LinkPayload.text(qr: Data([9]), shortCode: "AB")) != nil)
    }

    @Test func aPastedLinkWithSpacesAroundItAddsADevice() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        let model = app.devices(on: try #require(app.identity.burrow))
        let payload = LinkPayload.text(qr: Data([5, 6, 7]), shortCode: "K7Q2-9F3M")
        let adding = Task { await model.add(link: "\n " + payload + "  \n") }
        try await waitUntil {
            if case .compare = model.adding { true } else { false }
        }
        await model.confirmWords(match: true)
        await adding.value
        #expect(model.failure == nil)
        if case .added = model.adding {} else { Issue.record("Expected the device to be added, got \(String(describing: model.adding))") }
    }

    @Test func aDeviceCanBeRenamedFromAnyOfThePersonsDevices() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        let model = app.devices(on: try #require(app.identity.burrow))
        let device = try #require(model.devices.first { !$0.isThisDevice } ?? model.devices.first)
        await model.rename(device, to: "  Living Room iPad ")
        #expect(model.failure == nil)
        try await waitUntil { model.devices.contains { $0.id == device.id && $0.name == "Living Room iPad" } }
        await model.rename(device, to: "   ")
        #expect(model.devices.first { $0.id == device.id }?.name == "Living Room iPad")
    }

    @Test func onlyTheMainDeviceManagesTheOthers() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        let model = app.devices(on: try #require(app.identity.burrow))
        let this = try #require(model.devices.first { $0.isThisDevice })
        let other = try #require(model.devices.first { !$0.isThisDevice })
        #expect(!model.isMainDevice)
        #expect(model.mainDevice?.id == other.id)
        #expect(!model.canManage(other) && !model.canManage(this))

        await model.makeMain(this)
        try await waitUntil { model.isMainDevice }
        #expect(model.mainDevice?.id == this.id)
        #expect(model.canManage(other))
        #expect(!model.canManage(this))

        await model.remove(other)
        #expect(model.failure == nil)
        try await waitUntil { !model.devices.contains { $0.id == other.id } }
        #expect(model.devices.map(\.id) == [this.id])
    }

    @Test func exportedBuildFoldersAreNotListedAsHosts() async throws {
        let world = FakeWorld()
        let friend = FakeBuildHost(id: FakeScenario.hostPerson, name: "Studio Mac", world: world, catalog: FakeSamples.catalog())
        let folder = FakeBuildHost(id: "build-folder:test", name: "Test builds", world: world, catalog: FakeSamples.catalog(), origin: .buildFolder)
        let device = try await FakeDevice.make(world: world, person: FakeScenario.player, cloud: FakeSaveCloud(), hosts: [friend, folder])
        let app = AppModel(services: TestWorld.services(on: device))
        let model = app.devices(on: try #require(app.identity.burrow))
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await waitUntil { !model.hosts.isEmpty }
        #expect(model.hosts.map(\.name) == ["Studio Mac"])
        #expect(await device.client.hosts().count == 2)
    }

    @Test func theListPutsThisDeviceFirstThenTheMainDevice() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        let model = app.devices(on: try #require(app.identity.burrow))
        let entries = model.entries
        #expect(entries.first?.device.isThisDevice == true)
        #expect(Set(entries.map(\.id)) == Set(model.devices.map(\.id)))
        let others = entries.dropFirst().map(\.device)
        let mainFirst = others.sorted { ($0.isKeeper ? 1 : 0) > ($1.isKeeper ? 1 : 0) }
        #expect(others.map(\.id) == mainFirst.map(\.id))
    }

    @Test func aRingColourIsChosenForADeviceAndShownInTheList() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        let model = app.devices(on: try #require(app.identity.burrow))
        let device = try #require(model.entries.first?.device)
        await model.setRing("mint", of: device)
        #expect(model.failure == nil)
        try await waitUntil { model.entries.first?.device.color == "mint" }
    }

    @Test func aHostOnThisMacNeverSaysOfflineWhileItIsOn() {
        let host = BuildHost(id: PersonID("host-1"), name: "Oria build host", status: nil)
        let card = HostCard(person: "host-1", friendCode: "AAAA-BBBB-CCCC-DDDD", name: "Oria build host")
        #expect(HostEntry(host: host, thisMac: .on(card: card)).state == .connecting)
        #expect(HostEntry(host: host, thisMac: .on(card: card)).isThisMac)
        #expect(HostEntry(host: host, thisMac: .off).state == .offline)
        #expect(HostEntry(host: host, thisMac: nil).state == .offline)
        #expect(HostEntry(host: BuildHost(id: PersonID("host-2"), name: "Friend's", status: nil), thisMac: .on(card: card)).state == .offline)
    }

    @Test func aHostSaysWhatItIsBuildingAndWhatWaits() {
        let ready = HostStatus(engine: EngineID("nxnative"), engineCommit: "abc", targets: [], freeBytes: 1)
        var busy = ready
        busy.queued = 2
        #expect(HostEntry(host: BuildHost(id: PersonID("h"), name: "H", status: ready), thisMac: nil).state == .ready)
        #expect(HostEntry(host: BuildHost(id: PersonID("h"), name: "H", status: busy), thisMac: nil).state == .working(running: 0, waiting: 2))
    }
}

final class Seen<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Value] = []

    var values: [Value] { lock.withLock { stored } }

    func add(_ value: Value) { lock.withLock { stored.append(value) } }
}