#if os(macOS)
import PotooInterface
import ServiceManagement

extension Permission {
    public static let openAtLogin = Permission(
        "OpenAtLogin", title: "Open at Login", purpose: "Ring your other devices, even after a restart", symbol: "power", settings: .macLoginItems,
        state: {
            switch SMAppService.mainApp.status {
            case .enabled: .allowed
            case .requiresApproval: .denied
            default: .unavailable
            }
        },
        request: {}
    )
}

public final class LiveStandby: Standby {
    private let running = SleepHold(reason: "Ringing your other devices", allowsSleep: true)

    public init() {}

    public func setOpensAtLogin(_ on: Bool) async throws(Reason) {
        let app = SMAppService.mainApp
        do {
            if on {
                if app.status != .enabled { try app.register() }
            } else if [.enabled, .requiresApproval].contains(app.status) {
                try await app.unregister()
            }
        } catch {
            if on, app.status == .requiresApproval { return }
            throw Reason(error)
        }
    }

    public func loginItem() async -> LoginItem {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        default: .off
        }
    }

    public func keepRunning(_ on: Bool) async { running.set(on) }
}
#endif
