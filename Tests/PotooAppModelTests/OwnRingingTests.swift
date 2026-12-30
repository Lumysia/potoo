import BurrowCore
import BurrowFake
import Foundation
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing
@testable import PotooAppModel

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct OwnRingingTests {
    private let fake = FakeBurrow()

    private func app(on deviceClass: DeviceClass) async throws -> (AppModel, FakeDevice) {
        let device = try await FakeScenario.preview(deviceClass: deviceClass).device
        var services = TestWorld.services(on: device, burrow: .ready(fake.burrow), voice: PotooTestWorld.FakeVoice())
        if deviceClass == .mac { services.system.calls = nil }
        let app = AppModel(services: services)
        await app.services.settings.register(NoticeKind.definitions + [OwnRinging.definition], from: "notifications", for: nil)
        app.notices.settle = .zero
        app.notices.wording = NoticesTests.wording
        try await fake.burrow.data.register(DataKinds.all)
        return (app, device)
    }

    @Test func aMacRingsForWhatItNotifiesAboutOnlyWhileSwitchedOn() async throws {
        let (app, device) = try await app(on: .mac)
        let running = Task { await app.run() }
        defer { running.cancel() }
        try await eventually { await device.notifier.permission() != .undecided }
        let friend = try #require(fake.burrow.friends.directory.friends.first { !$0.isMuted }).id
        fake.receive(.text("Early"), from: friend)
        try await eventually { await device.notifier.thread("chat-\(friend)")?.body == "Early" }
        #expect(fake.ownRings.isEmpty && !app.ringing.isOn)
        #expect(await !device.standby.opensAtLogin)

        await app.ringing.set(true)
        #expect(app.ringing.isOn)
        #expect(await device.standby.opensAtLogin)
        #expect(await device.standby.isKeptRunning)
        fake.receive(.text("Later"), from: friend)
        try await eventually { fake.ownRings.count == 1 }
        guard case .message = fake.ownRings[0] else { Issue.record("\(fake.ownRings)"); return }
        _ = fake.requestFriendship(from: Profile(name: "Quill"))
        try await eventually { fake.ownRings.count == 2 }
        #expect(fake.ownRings[1] == .news)

        _ = try fake.joinCall(as: friend)
        try await eventually { fake.ownRings.last == .call }

        await device.standby.refuse(.unsupported)
        await app.ringing.set(false)
        #expect(!app.ringing.isOn && app.ringing.failure == .unsupported)
        #expect(await !device.standby.isKeptRunning)
        await device.standby.refuse(nil)
        await app.ringing.reload()
        #expect(await !device.standby.opensAtLogin)
    }

    @Test func theLoginItemFollowsWhoeverIsOpen() async throws {
        let (app, device) = try await app(on: .mac)
        await app.ringing.set(true)
        await device.standby.approve(false)
        await app.ringing.reload()
        #expect(app.ringing.needsApproval)
        await device.standby.approve(true)

        let signedOut = AppModel(services: TestWorld.services(on: device, burrow: FakeBurrow.open(needsSetup: true)))
        let running = Task { await signedOut.run() }
        try await eventually { await !device.standby.opensAtLogin }
        #expect(await !device.standby.isKeptRunning)
        running.cancel()
        await running.value

        await app.ringing.reload()
        #expect(await device.standby.opensAtLogin)
        #expect(await device.standby.isKeptRunning)
    }

    @Test func aRefusedLoginItemLeavesTheSwitchOff() async throws {
        let (app, device) = try await app(on: .mac)
        await device.standby.refuse(.unsupported)
        await app.ringing.set(true)
        #expect(!app.ringing.isOn)
        #expect(app.ringing.failure == .unsupported)
        #expect(try await !self.app(on: .iPhone).0.ringing.isOffered)
    }

    @Test func lettingOnlyMyMacRingDropsTheAddressesFriendsKnew() async throws {
        let (app, _) = try await app(on: .iPhone)
        let bells = app.bells
        await bells.use(BellWays.newAddress())
        await bells.setHolders(.ownDevices)
        #expect(bells.holders == .ownDevices && bells.bells.isEmpty)
        let address = BellWays.newAddress()
        await bells.use(address)
        let options = await fake.burrow.network.settings().options
        #expect(options.bellHolders == .ownDevices && options.bells == [.post(address)])
        await bells.setHolders(.friends)
        #expect(bells.address == address)
    }

    @Test func aMacTellsTheOthersThatItRings() async throws {
        let (app, device) = try await app(on: .mac)
        try await OwnDevice.announce(device.info, to: fake.burrow)
        let following = Task { await app.bells.followMacs() }
        defer { following.cancel() }
        try await eventually { !app.bells.macs.isEmpty }
        #expect(app.bells.ringingMacs.isEmpty)
        await app.ringing.set(true)
        let mac = fake.burrow.identity.thisDevice
        try await eventually { app.bells.ringingMacs == [mac] }
        try await OwnDevice.announce(device.info, to: fake.burrow)
        await app.ringing.set(false)
        try await eventually { app.bells.ringingMacs.isEmpty }
    }
}
