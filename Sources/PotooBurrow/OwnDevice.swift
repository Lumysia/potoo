import BurrowCore
import Foundation
import PotooInterface

public actor OwnDevice {
    private static let details = PerDeviceRecords<DeviceDetails>(DeviceDetails.self)
    private var keeping: Task<Void, Never>?

    public init() {}

    public func connect(_ info: DeviceInfo, to burrow: Burrow) async {
        keeping?.cancel()
        let events = burrow.events()
        let changes = burrow.data.changes(in: Self.details)
        try? await Self.announce(info, to: burrow)
        keeping = Task {
            await withTaskGroup { group in
                group.addTask {
                    for await event in events {
                        if case .devicesChanged = event { try? await Self.settleRing(on: burrow) }
                    }
                }
                group.addTask {
                    for await _ in changes { try? await Self.settleRing(on: burrow) }
                }
            }
        }
    }

    public func disconnect() {
        keeping?.cancel()
        keeping = nil
    }

    public static func announce(_ info: DeviceInfo, to burrow: Burrow, now: Date = Date()) async throws(Reason) {
        do {
            let known = try await burrow.data.values(in: details)[burrow.identity.thisDevice]
            let current = DeviceDetails(deviceClass: info.deviceClass, os: info.os, linked: known?.linked ?? now, recordsAs: info.id, ringsOthers: known?.ringsOthers, limitsPosts: true)
            if current != known { try await burrow.data.set(current, in: details) }
            try await settleRing(on: burrow)
        } catch {
            throw Reason(error)
        }
    }

    static func settleRing(on burrow: Burrow) async throws(BurrowError) {
        let joined = try await burrow.data.values(in: details).mapValues(\.linked)
        let devices = await MainActor.run { burrow.identity.devices.all }
        guard let this = devices.first(where: \.isThisDevice) else { return }
        let wearer = { (device: Device) in DeviceRing.Wearer(id: device.id.description, color: device.color, joined: joined[device.id]) }
        let color = DeviceRing.settled(wearer(this), among: devices.filter { !$0.isThisDevice }.map(wearer))
        guard color != this.color else { return }
        try await burrow.identity.renameDevice(this.id, to: this.name, color: color)
    }
}
