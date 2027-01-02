import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

/// Whether this Mac rings the player's other devices for what it would notify about itself.
@Observable
public final class OwnRinging {
    public nonisolated static let setting: SettingID = "app.ring-other-devices"
    static let details = PerDeviceRecords<DeviceDetails>(DeviceDetails.self)
    private static let log = Log("own-ringing")

    public private(set) var isOn = false
    /// Whether the system waits for the player to allow that Potoo opens at login.
    public private(set) var needsApproval = false
    public var failure: Reason?

    private let identity: IdentityModel
    private let services: AppServices

    init(identity: IdentityModel, services: AppServices) {
        self.identity = identity
        self.services = services
    }

    public var isOffered: Bool { services.system.standby != nil }

    public func set(_ on: Bool) async {
        guard let standby = services.system.standby else { return }
        if on {
            failure = await attempt {
                try await standby.setOpensAtLogin(true)
                try await self.save(true)
            }
        } else {
            let unsaved = await attempt { try await self.save(false) }
            let refusal = await attempt { try await standby.setOpensAtLogin(false) }
            failure = unsaved ?? refusal
        }
        await reload()
        if let burrow = await identity.settled() { await tellOthers(on: burrow) }
    }

    private func save(_ on: Bool) async throws(Reason) {
        try await services.settings.set(Self.setting, to: on ? .bool(true) : nil, layer: .device, for: nil)
    }

    public func reload() async {
        guard let standby = services.system.standby else { return }
        isOn = await services.settings.value(of: Self.setting, for: nil)?.value == .bool(true)
        await standby.keepRunning(isOn)
        await settleLogin(on: standby)
    }

    /// Without a player who is online there is nothing to ring for.
    func rest() async {
        guard let standby = services.system.standby else { return }
        isOn = false
        await standby.keepRunning(false)
        await settleLogin(on: standby)
    }

    /// The login item is the Mac's while the switch is the player's, so it follows whoever is open.
    private func settleLogin(on standby: any Standby) async {
        let item = await standby.loginItem()
        if (item == .off) == isOn, let reason = await attempt({ try await standby.setOpensAtLogin(self.isOn) }) {
            Self.log.problem("step=login reason=\(reason.code)")
        }
        needsApproval = isOn ? await standby.loginItem() == .needsApproval : false
    }

    func follow(_ burrow: Burrow) async {
        guard isOffered else { return }
        await reload()
        await tellOthers(on: burrow)
    }

    func ring(for ring: OwnRing) async {
        guard isOn, let burrow = identity.burrow else { return }
        await burrow.network.ringOwnDevices(for: ring)
        Self.log.note("asked to ring")
    }

    private func tellOthers(on burrow: Burrow) async {
        do {
            guard var own = try await burrow.data.values(in: Self.details)[burrow.identity.thisDevice], (own.ringsOthers ?? false) != isOn else { return }
            own.ringsOthers = isOn ? true : nil
            try await burrow.data.set(own, in: Self.details)
        } catch {
            Self.log.problem("step=tell reason=\(Reason(error).logged)")
        }
    }
}

extension OwnRinging {
    public nonisolated static let definition = SettingDefinition(
        id: setting,
        kind: .toggle,
        title: "Ring My Other Devices",
        group: "Notifications",
        defaultValue: Varying(.bool(false)),
        scope: .app,
        layers: [.device],
        effect: .immediately,
        delivery: .module
    )
}

extension Notice {
    /// What the player's other devices ring for when they are closed; nil for what only matters
    /// on this device.
    var ring: OwnRing? {
        switch self {
        case .message(let message, _, _): .message(message.id)
        case .invitation(_, let message, _, _): .message(message)
        case .call(_, _, let isMissed): isMissed ? nil : .call
        case .friendRequest, .friendAccepted, .comment, .groupAdded, .deviceRequest, .security: .news
        case .unsent, .roomLine, .roomRequest, .game: nil
        }
    }
}
