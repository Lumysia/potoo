import BurrowCore
import Foundation
import PotooInterface

/// This device's part in the person's devices list: it tells the others what it is and takes a
/// ring colour no other device of the person wears.
public enum OwnDevice {
    /// Writes this device's details, keeping the date it first did, and gives it a ring colour
    /// when it has none. Called each time Burrow opens, so a system update shows.
    public static func announce(_ info: DeviceInfo, to burrow: Burrow, now: Date = Date()) async throws(Reason) {
        let kind = PerDeviceRecords<DeviceDetails>(DeviceDetails.self)
        do {
            let known = try await burrow.data.values(in: kind)[burrow.identity.thisDevice]
            let details = DeviceDetails(deviceClass: info.deviceClass, os: info.os, linked: known?.linked ?? now, recordsAs: info.id)
            if details != known { try await burrow.data.set(details, in: kind) }
            try await giveRing(to: burrow)
        } catch {
            throw Reason(error)
        }
    }

    static func giveRing(to burrow: Burrow) async throws(BurrowError) {
        let devices = await MainActor.run { burrow.identity.devices.all }
        guard let this = devices.first(where: \.isThisDevice), this.color == nil else { return }
        let color = DeviceRing.unused(besides: devices.compactMap(\.color))
        try await burrow.identity.renameDevice(this.id, to: this.name, color: color)
    }
}
