import Foundation
import PotooInterface
#if canImport(UserNotifications)
import UserNotifications
#endif

public struct LiveNotifier: Notifier {
    public init() {}

    public func post(_ notification: AppNotification) async {
        #if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        if let link = notification.link { content.userInfo = ["link": link.absoluteString] }
        try? await center.add(UNNotificationRequest(identifier: notification.id, content: content, trigger: nil))
        #endif
    }

    public func withdraw(_ id: String) async {
        #if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
        #endif
    }
}
