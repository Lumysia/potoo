import BurrowCore
import PotooInterface

public struct PlayedDevice: Hashable, Sendable {
    public var name: String?
    public var color: String?

    public static let others = PlayedDevice(name: nil, color: nil)
}

public struct PlayedDevices: Sendable {
    public struct Share: Hashable, Sendable {
        public var device: PlayedDevice
        public var played: Duration
    }

    private var owners: [DeviceRef: PlayedDevice] = [:]
    private var order: [PlayedDevice] = []

    init(_ devices: [Device], details: [Device.ID: DeviceDetails], this: DeviceRef) {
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
