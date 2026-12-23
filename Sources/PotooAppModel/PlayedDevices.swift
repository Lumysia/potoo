import PotooInterface
import struct BurrowCore.Device

/// One of the person's devices in a game's play record, by the name and ring colour the Devices
/// list shows it with.
public struct PlayedDevice: Hashable, Sendable {
    /// Two devices of one name are told apart by a number. Nil for `others`.
    public var name: String?
    public var color: String?

    /// Every device the list doesn't name, together: one that was removed, or one that hasn't
    /// said yet which play records are its own.
    public static let others = PlayedDevice(name: nil, color: nil)
}

/// Whose play time is whose, in the order of the Devices list with `others` last.
public struct PlayedDevices: Sendable {
    public struct Share: Hashable, Sendable {
        public var device: PlayedDevice
        public var played: Duration
    }

    private var owners: [DeviceID: PlayedDevice] = [:]
    private var order: [PlayedDevice] = []

    init(_ devices: [Device], details: [Device.ID: DeviceDetails], this: DeviceID) {
        var named: [String: Int] = [:]
        for device in devices {
            named[device.name, default: 0] += 1
            let count = named[device.name, default: 1]
            let played = PlayedDevice(name: count == 1 ? device.name : "\(device.name) (\(count))", color: device.color)
            order.append(played)
            if let records = device.isThisDevice ? this : details[device.id]?.recordsAs { owners[records] = played }
        }
        order.append(.others)
    }

    public func shares(of period: PlayedPeriod) -> [Share] {
        let totals = Dictionary(period.byDevice.map { (owners[$0.key] ?? .others, $0.value) }, uniquingKeysWith: +)
        return order.compactMap { device in totals[device].map { Share(device: device, played: $0) } }
    }

    public func devices(in periods: [PlayedPeriod]) -> [PlayedDevice] {
        let played = Set(periods.flatMap { $0.byDevice.keys.map { owners[$0] ?? .others } })
        return order.filter(played.contains)
    }
}
