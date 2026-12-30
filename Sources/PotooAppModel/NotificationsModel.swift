import Observation
import PotooInterface

extension NoticeKind {
    public var setting: SettingID { SettingID(rawValue: "app.notifications.\(rawValue)") }

    public static let definitions = allCases.filter(\.hasSwitch).map(\.definition)

    public var definition: SettingDefinition {
        SettingDefinition(
            id: setting,
            kind: .toggle,
            title: title,
            group: "Notifications",
            defaultValue: Varying(.bool(true)),
            scope: .app,
            layers: [.device],
            effect: .immediately,
            delivery: .module
        )
    }

    private var title: LocalizedText {
        switch self {
        case .message: "Messages"
        case .call: "Calls"
        case .unsent: "Messages not sent yet"
        case .invitation: "Invitations to play"
        case .friendRequest: "Friend requests"
        case .friendAccepted: "Accepted friend requests"
        case .roomChat: "Room chat"
        case .roomRequest: "People asking to join your room"
        case .comment: "Comments"
        case .groupAdded: "Being added to a group"
        case .deviceRequest: "Devices asking to join"
        case .security: "Security warnings"
        case .game: "Games ready, stopped or with an update"
        }
    }
}

@Observable
public final class NotificationsModel {
    public private(set) var permission = NoticePermission.undecided
    public private(set) var off: Set<NoticeKind> = []
    public var failure: Reason?

    /// What there is to be told of here.
    public let kinds: [NoticeKind]
    private let notifier: any Notifier
    private let settings: any SettingsStore

    public init(services: AppServices) {
        notifier = services.system.notifier
        settings = services.settings
        kinds = NoticeKind.allCases.filter { $0.hasSwitch && ($0 != .call || services.voice != nil) }
    }

    public func follow() async {
        let changes = settings.changes()
        await reload()
        for await setting in changes where NoticeKind.allCases.contains(where: { $0.setting == setting }) {
            await reload()
        }
    }

    public func reload() async {
        permission = await notifier.permission()
        var off: Set<NoticeKind> = []
        for kind in NoticeKind.allCases.filter(\.hasSwitch) where await settings.value(of: kind.setting, for: nil)?.value == .bool(false) {
            off.insert(kind)
        }
        self.off = off
    }

    public func askPermission() async {
        permission = await notifier.askPermission()
    }

    public func set(_ kind: NoticeKind, on: Bool) async {
        if on { off.remove(kind) } else { off.insert(kind) }
        failure = await attempt { try await self.settings.set(kind.setting, to: on ? nil : .bool(false), layer: .device, for: nil) }
        await reload()
    }
}
