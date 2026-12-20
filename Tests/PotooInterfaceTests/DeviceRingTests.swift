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
}
