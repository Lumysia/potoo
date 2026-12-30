import BurrowCore
import BurrowFake
import Foundation
import Observation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct DevicesModelTests {
    @Test func aScannedCodeAddsADeviceAfterTheWordsMatch() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        let model = app.devices(on: try #require(app.identity.burrow))
        let before = model.devices.count
        let payload = LinkPayload.text(qr: Data([1, 2, 3, 4]), shortCode: "K7Q2-9F3M")
        let adding = Task { await model.add(link: payload) }
        try await eventually {
            if case .compare = model.adding { true } else { false }
        }
        await model.confirmWords(match: true, for: "test")
        await adding.value
        #expect(model.failure == nil)
        if case .added = model.adding {} else { Issue.record("Expected the device to be added, got \(String(describing: model.adding))") }
        try await eventually { model.devices.count == before + 1 }
    }

    @Test func theWordsStayOnScreenWhileWaitingForTheNewDevice() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        let model = app.devices(on: try #require(app.identity.burrow))
        let payload = LinkPayload.text(qr: Data([1, 2, 3, 4]), shortCode: "K7Q2-9F3M")
        let seen = Seen<Bool>()
        seen.followWhatLeaves { if case .compare(_, let confirmed) = model.adding { confirmed } else { nil } }
        let adding = Task { await model.add(link: payload) }
        try await eventually { if case .compare = model.adding { true } else { false } }
        await model.confirmWords(match: true, for: "test")
        await adding.value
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
        try await eventually {
            if case .compare = model.adding { true } else { false }
        }
        await model.confirmWords(match: true, for: "test")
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
        try await eventually { model.devices.contains { $0.id == device.id && $0.name == "Living Room iPad" } }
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

        await model.makeMain(this, for: "test")
        try await eventually { model.isMainDevice }
        #expect(model.mainDevice?.id == this.id)
        #expect(model.canManage(other))
        #expect(!model.canManage(this))

        await model.remove(other, for: "test")
        #expect(model.failure == nil)
        try await eventually { !model.devices.contains { $0.id == other.id } }
        #expect(model.devices.map(\.id) == [this.id])
    }

    private func mainDevice() async throws -> (model: DevicesModel, burrow: Burrow, owner: FakeOwnerCheck) {
        let device = try await FakeScenario.standard(deviceClass: .mac).device
        let app = AppModel(services: TestWorld.services(on: device))
        let burrow = try #require(app.identity.burrow)
        try await burrow.identity.handOverKeeper(to: burrow.identity.thisDevice)
        let model = app.devices(on: burrow)
        try await eventually { model.isMainDevice }
        return (model, burrow, device.owner)
    }

    @Test func theMainDeviceChangesNothingWithoutItsOwner() async throws {
        let (model, burrow, owner) = try await mainDevice()
        let other = try #require(model.devices.first { !$0.isThisDevice })
        await owner.setAnswer(.fails(.cancelled))
        await model.makeMain(other, for: "test")
        await model.remove(other, for: "test")
        #expect(await owner.asked == 2)
        #expect(model.refusal == nil)
        #expect(burrow.identity.devices.keeper?.isThisDevice == true)
        #expect(burrow.identity.devices.all.contains { $0.id == other.id })

        await owner.setAnswer(.fails(.devicePasscodeNeeded))
        await model.remove(other, for: "test")
        #expect(model.refusal == .devicePasscodeNeeded)
        #expect(burrow.identity.devices.all.contains { $0.id == other.id })

        await owner.setAnswer(.passes)
        await model.makeMain(other, for: "test")
        try await eventually { burrow.identity.devices.keeper?.id == other.id }
    }

    @Test func aNewDeviceWaitsForTheMainDevicesOwner() async throws {
        let (model, _, owner) = try await mainDevice()
        let before = model.devices.count
        let adding = Task { await model.add(link: LinkPayload.text(qr: Data([1, 2, 3, 4]), shortCode: "K7Q2-9F3M")) }
        try await eventually {
            if case .compare = model.adding { true } else { false }
        }
        await owner.setAnswer(.fails(.cancelled))
        await model.confirmWords(match: true, for: "test")
        guard case .compare(_, confirmed: false) = model.adding else {
            Issue.record("Expected the words to wait, got \(String(describing: model.adding))")
            await model.cancelAdding()
            return
        }
        #expect(model.devices.count == before)
        await owner.setAnswer(.passes)
        await model.confirmWords(match: true, for: "test")
        await adding.value
        try await eventually { model.devices.count == before + 1 }
    }

    @Test func aRequestStaysUntilTheOwnerApprovesIt() async throws {
        let device = try await FakeScenario.standard(deviceClass: .mac).device
        let fake = FakeBurrow()
        let burrow = fake.burrow
        try await burrow.identity.handOverKeeper(to: burrow.identity.thisDevice)
        let model = DevicesModel(burrow: burrow, owner: device.owner)
        try await eventually { model.isMainDevice }
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await eventually {
            if model.requests.isEmpty { _ = fake.requestDevice(named: "Tablet") }
            return !model.requests.isEmpty
        }
        let request = try #require(model.requests.first)
        await device.owner.setAnswer(.fails(.cancelled))
        await model.approve(request, for: "test")
        #expect(model.requests.contains { $0.id == request.id })
        await device.owner.setAnswer(.passes)
        await model.approve(request, for: "test")
        #expect(!model.requests.contains { $0.id == request.id })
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
        try await eventually { model.entries.first?.device.color == "mint" }
    }

    @Test func choosingARingAnotherDeviceWearsTradesTheTwo() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        let model = app.devices(on: try #require(app.identity.burrow))
        let devices = model.entries.map(\.device)
        try #require(devices.count >= 2)
        let (this, other) = (devices[0], devices[1])
        await model.setRing("mint", of: this)
        await model.setRing("indigo", of: other)
        try await eventually { model.devices.first { $0.id == other.id }?.color == "indigo" && model.devices.first { $0.id == this.id }?.color == "mint" }

        let chosen = try #require(model.devices.first { $0.id == this.id })
        await model.setRing("indigo", of: chosen)
        #expect(model.failure == nil)
        try await eventually { model.devices.first { $0.id == this.id }?.color == "indigo" && model.devices.first { $0.id == other.id }?.color == "mint" }
    }
}

final class Seen<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Value] = []

    var values: [Value] { lock.withLock { stored } }

    func add(_ value: Value) { lock.withLock { stored.append(value) } }

    /// Notes every state as the next one replaces it, also one gone before `Observations` would look.
    @MainActor func followWhatLeaves(_ state: @escaping @MainActor () -> Value?) {
        withObservationTracking { _ = state() } onChange: {
            MainActor.assumeIsolated {
                if let leaving = state() { self.add(leaving) }
                self.followWhatLeaves(state)
            }
        }
    }
}
