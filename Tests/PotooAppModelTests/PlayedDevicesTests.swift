import BurrowCore
import Foundation
import PotooInterface
import Testing
@testable import PotooAppModel

struct PlayedDevicesTests {
    private typealias Records = PotooInterface.DeviceID

    private let mac = Device(id: Self.id("a"), name: "Mac", color: "teal", isThisDevice: true, isKeeper: true)
    private let phone = Device(id: Self.id("b"), name: "iPhone", color: "orange", isThisDevice: false, isKeeper: false)
    private let secondPhone = Device(id: Self.id("c"), name: "iPhone", color: "pink", isThisDevice: false, isKeeper: false)

    private static func id(_ first: Character) -> Device.ID {
        Device.ID(String(first) + String(repeating: "0", count: 51))!
    }

    private func details(_ records: Records?) -> DeviceDetails {
        DeviceDetails(deviceClass: .iPhone, os: OSVersion(26), linked: .distantPast, recordsAs: records)
    }

    private func day(_ byDevice: [Records: Duration]) -> PlayedPeriod {
        PlayedPeriod(start: .distantPast, byDevice: byDevice)
    }

    @Test func eachPartWearsItsDevicesNameAndRingInTheListsOrder() {
        let devices = PlayedDevices([mac, phone, secondPhone], details: [phone.id: details("p1"), secondPhone.id: details("p2")], this: "m")
        let played = day(["p2": .seconds(60), "m": .seconds(120), "p1": .seconds(180)])
        #expect(devices.shares(of: played) == [
            .init(device: PlayedDevice(name: "Mac", color: "teal"), played: .seconds(120)),
            .init(device: PlayedDevice(name: "iPhone", color: "orange"), played: .seconds(180)),
            .init(device: PlayedDevice(name: "iPhone (2)", color: "pink"), played: .seconds(60)),
        ])
    }

    @Test func aRemovedDeviceAndOneThatHasNotSaidItsRecordsAreOneNeutralPart() {
        let devices = PlayedDevices([mac, phone], details: [phone.id: details(nil), secondPhone.id: details("gone")], this: "m")
        let played = day(["gone": .seconds(60), "p1": .seconds(120), "m": .seconds(30)])
        #expect(devices.shares(of: played).map(\.device) == [PlayedDevice(name: "Mac", color: "teal"), .others])
        #expect(devices.shares(of: played).last?.played == .seconds(180))
    }

    @Test func onlyDevicesWithPlayAreNamed() {
        let devices = PlayedDevices([mac, phone], details: [phone.id: details("p1")], this: "m")
        #expect(devices.devices(in: [day(["p1": .seconds(60)]), day(["p1": .seconds(90)])]) == [PlayedDevice(name: "iPhone", color: "orange")])
    }
}
