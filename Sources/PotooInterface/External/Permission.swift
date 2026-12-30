public enum PermissionTag: IdentifierTag {}

/// Which permission it is. For one the system wants a reason for in the app's property list, the
/// part of that key between `NS` and `UsageDescription`.
public typealias PermissionID = Identifier<PermissionTag>

extension Identifier where Tag == PermissionTag {
    public static let notifications: Self = "Notifications"
    public static let localNetwork: Self = "LocalNetwork"
    public static let faceID: Self = "FaceID"
}

public enum PermissionState: Hashable, Sendable {
    case notAsked
    case allowed
    /// Only the system's settings change it: the system asks once.
    case denied
    /// It was asked for, and nothing tells the answer now.
    case unknown
    /// This device, or Potoo as it is set, has no use for it.
    case unavailable
}

/// Where the system's settings keep the answer. An iPhone and iPad have one page for everything an
/// app may do, and one for its notifications.
public enum PermissionSettings: Hashable, Sendable {
    case ofTheApp
    case notifications
    /// A list in Privacy & Security of a Mac's System Settings, by the name the system has for it.
    case macPrivacy(String)
    case macLoginItems
}

/// Something the system gives a feature only once the person allows it. The feature declares it
/// where it lives and hands it to the assembly (an engine through `EngineSet.permissions`); the
/// page of permissions and the setup guide show whatever was handed over.
public struct Permission: Identifiable, Sendable {
    public let id: PermissionID
    public let title: LocalizedText
    /// What Potoo does with it, in a few words.
    public let purpose: LocalizedText
    public let symbol: String
    public let settings: PermissionSettings
    /// Whether only trying it tells the state, which is too much to repeat while the page is open.
    public let isTriedOut: Bool
    private let read: @Sendable () async -> PermissionState
    private let request: @Sendable () async -> PermissionState

    /// `state` never makes the system ask. `ask` does, and returns what came of it.
    public init(
        _ id: PermissionID, title: LocalizedText, purpose: LocalizedText, symbol: String, settings: PermissionSettings = .ofTheApp, isTriedOut: Bool = false,
        state: @escaping @Sendable () async -> PermissionState, ask: @escaping @Sendable () async -> PermissionState
    ) {
        self.id = id
        self.title = title
        self.purpose = purpose
        self.symbol = symbol
        self.settings = settings
        self.isTriedOut = isTriedOut
        read = state
        request = ask
    }

    /// For one whose state says all there is to know once the question is answered.
    public init(
        _ id: PermissionID, title: LocalizedText, purpose: LocalizedText, symbol: String, settings: PermissionSettings = .ofTheApp,
        state: @escaping @Sendable () async -> PermissionState, request: @escaping @Sendable () async -> Void
    ) {
        self.init(id, title: title, purpose: purpose, symbol: symbol, settings: settings, state: state) {
            await request()
            return await state()
        }
    }

    public func state() async -> PermissionState { await read() }

    /// Makes the system ask, if it still does.
    public func ask() async -> PermissionState { await request() }
}

extension Permission {
    public static func notifications(of notifier: any Notifier) -> Permission {
        Permission(
            .notifications, title: "Notifications", purpose: "Messages, calls, invitations and your games", symbol: "bell.badge", settings: .notifications,
            state: {
                switch await notifier.permission() {
                case .undecided: .notAsked
                case .allowed: .allowed
                case .denied: .denied
                }
            },
            request: { _ = await notifier.askPermission() }
        )
    }
}
