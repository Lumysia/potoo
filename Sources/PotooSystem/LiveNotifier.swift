import Foundation
import PotooInterface
#if canImport(UserNotifications)
import UserNotifications
#endif

public struct LiveNotifier: Notifier {
    public init() {}

    #if canImport(UserNotifications)
    public func post(_ notification: AppNotification) async {
        let center = UNUserNotificationCenter.current()
        guard Self.permission(of: await center.notificationSettings()) == .allowed else { return }
        let content = UNMutableNotificationContent()
        content.title = notification.title
        if let subtitle = notification.subtitle { content.subtitle = subtitle }
        content.body = notification.body
        content.threadIdentifier = notification.thread
        content.categoryIdentifier = notification.kind.rawValue
        content.sound = notification.kind == .roomChat ? nil : .default
        content.userInfo = [AppNotification.linkKey: notification.link?.absoluteString, AppNotification.actionKey: notification.action?.absoluteString].compactMapValues { $0 }
        let trigger = notification.delay > .zero ? UNTimeIntervalNotificationTrigger(timeInterval: notification.delay / .seconds(1), repeats: false) : nil
        try? await center.add(UNNotificationRequest(identifier: notification.thread, content: content, trigger: trigger))
    }

    public func withdraw(_ thread: String) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [thread])
        let delivered = await center.deliveredNotifications().filter { $0.request.content.threadIdentifier == thread }.map(\.request.identifier)
        center.removeDeliveredNotifications(withIdentifiers: delivered)
    }

    public func badge(_ count: Int) async {
        try? await UNUserNotificationCenter.current().setBadgeCount(count)
    }

    public func permission() async -> NoticePermission {
        Self.permission(of: await UNUserNotificationCenter.current().notificationSettings())
    }

    public func askPermission() async -> NoticePermission {
        let known = await permission()
        guard known == .undecided else { return known }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        return await permission()
    }

    public func pushTokens() async -> AsyncStream<Data> {
        #if os(iOS)
        await PushRegistration.shared.tokens()
        #else
        AsyncStream { $0.finish() }
        #endif
    }

    private static func permission(of settings: UNNotificationSettings) -> NoticePermission {
        switch settings.authorizationStatus {
        case .notDetermined: .undecided
        case .denied: .denied
        default: .allowed
        }
    }
    #else
    public func post(_ notification: AppNotification) async {}

    public func withdraw(_ thread: String) async {}

    public func badge(_ count: Int) async {}

    public func permission() async -> NoticePermission { .denied }

    public func askPermission() async -> NoticePermission { .denied }

    public func pushTokens() async -> AsyncStream<Data> { AsyncStream { $0.finish() } }
    #endif
}
