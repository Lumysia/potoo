import Foundation
import PotooInterface
import Testing

struct DeviceRingTests {
    @Test func theFirstDeviceGetsTheFirstColour() {
        #expect(DeviceRing.unused(besides: []) == DeviceRing.colors[0])
    }

    @Test func aDeviceTakesAColourNoOtherDeviceWears() {
        let taken = Array(DeviceRing.colors.prefix(3))
        #expect(DeviceRing.unused(besides: taken) == DeviceRing.colors[3])
    }

    @Test func whenEveryColourIsWornTheLeastWornGoes() {
        let taken = DeviceRing.colors + [DeviceRing.colors[0], DeviceRing.colors[1]]
        #expect(DeviceRing.unused(besides: taken) == DeviceRing.colors[2])
    }

    let blue = DeviceRing.colors[0]
    let orange = DeviceRing.colors[1]
    let first = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aDeviceThatJoinedLaterGivesUpARingAnEarlierDeviceWears() {
        let mac = DeviceRing.Wearer(id: "b", color: blue, joined: first)
        let tablet = DeviceRing.Wearer(id: "a", color: blue, joined: first.addingTimeInterval(1_800))
        #expect(DeviceRing.settled(tablet, among: [mac]) == orange)
        #expect(DeviceRing.settled(mac, among: [tablet]) == blue)
    }

    @Test func devicesThatJoinedTogetherAreToldApartByTheirIds() {
        let one = DeviceRing.Wearer(id: "a", color: blue, joined: first)
        let two = DeviceRing.Wearer(id: "b", color: blue, joined: first)
        #expect(DeviceRing.settled(one, among: [two]) == blue)
        #expect(DeviceRing.settled(two, among: [one]) == orange)
    }

    @Test func whileAJoinDateIsOnTheWayBothDevicesKeepTheirRing() {
        let known = DeviceRing.Wearer(id: "b", color: blue, joined: first)
        let unknown = DeviceRing.Wearer(id: "a", color: blue, joined: nil)
        #expect(DeviceRing.settled(known, among: [unknown]) == blue)
        #expect(DeviceRing.settled(DeviceRing.Wearer(id: "a", color: blue, joined: first), among: [DeviceRing.Wearer(id: "b", color: blue, joined: nil)]) == blue)
    }

    @Test func aRingIsKeptWhenNoColourIsFree() {
        let others = DeviceRing.colors.enumerated().map { DeviceRing.Wearer(id: "\($0.offset)", color: $0.element, joined: first) }
        let late = DeviceRing.Wearer(id: "late", color: blue, joined: first.addingTimeInterval(60))
        #expect(DeviceRing.settled(late, among: others) == blue)
    }

    @Test func aDeviceWithoutARingTakesAFreeOne() {
        let mac = DeviceRing.Wearer(id: "b", color: blue, joined: first)
        #expect(DeviceRing.settled(DeviceRing.Wearer(id: "a", color: nil, joined: nil), among: [mac]) == orange)
    }
}
