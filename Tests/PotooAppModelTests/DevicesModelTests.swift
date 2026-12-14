import Foundation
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
}
