import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct OwnDeviceTests {
    let info = DeviceInfo(id: DeviceRef("this"), deviceClass: .iPad, os: OSVersion(26, 2), gpuArchitecture: "applegpu_g16p")

    @Test func aDeviceTellsItsKindAndKeepsTheDateItFirstJoined() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .iPad)
        guard case .ready(let burrow) = services.burrow else { Issue.record("no identity"); return }
        try await burrow.data.register([DeviceDetails.self])
        let kind = PerDeviceRecords<DeviceDetails>(DeviceDetails.self)
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        try await OwnDevice.announce(info, to: burrow, now: first)
        #expect(try await burrow.data.values(in: kind)[burrow.identity.thisDevice] == DeviceDetails(deviceClass: .iPad, os: OSVersion(26, 2), linked: first, recordsAs: "this", limitsPosts: true))
        var updated = info
        updated.os = OSVersion(26, 3)
        try await OwnDevice.announce(updated, to: burrow, now: first.addingTimeInterval(86_400))
        #expect(try await burrow.data.values(in: kind)[burrow.identity.thisDevice] == DeviceDetails(deviceClass: .iPad, os: OSVersion(26, 3), linked: first, recordsAs: "this", limitsPosts: true))
    }

    @Test func aDeviceWithoutARingTakesOneNoOtherDeviceWears() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .iPad)
        guard case .ready(let burrow) = services.burrow else { Issue.record("no identity"); return }
        try await burrow.data.register([DeviceDetails.self])
        let this = try #require(await MainActor.run { burrow.identity.devices.all.first { $0.isThisDevice } })
        try await burrow.identity.renameDevice(this.id, to: this.name, color: nil)
        let others = await MainActor.run { burrow.identity.devices.all.filter { !$0.isThisDevice }.compactMap(\.color) }
        try await OwnDevice.announce(info, to: burrow)
        let devices = await MainActor.run { burrow.identity.devices.all }
        #expect(devices.first { $0.isThisDevice }?.color == DeviceRing.unused(besides: others))
        let before = devices.first { $0.isThisDevice }?.color
        try await OwnDevice.announce(info, to: burrow)
        #expect(await MainActor.run { burrow.identity.devices.all.first { $0.isThisDevice }?.color } == before)
    }

    @Test func aConnectedDeviceTakesARingAgainWhenTheListLeavesItWithout() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .iPad)
        guard case .ready(let burrow) = services.burrow else { Issue.record("no identity"); return }
        try await burrow.data.register([DeviceDetails.self])
        let own = OwnDevice()
        await own.connect(info, to: burrow)
        let this = try #require(await MainActor.run { burrow.identity.devices.thisDevice })
        try await burrow.identity.renameDevice(this.id, to: this.name, color: nil)
        try await eventually { await MainActor.run { burrow.identity.devices.thisDevice?.color } != nil }
        await own.disconnect()
    }
}
