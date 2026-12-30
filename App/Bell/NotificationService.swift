import Foundation
import PotooBell
import UserNotifications

/// Runs for each push while Potoo is closed: opens the bell and turns the push into the message.
/// It reads the shared folder and the keychain, and goes nowhere near the network or Burrow's store.
final class NotificationService: UNNotificationServiceExtension {
    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        contentHandler(Self.content(for: request.content) ?? request.content)
    }

    private static func content(for push: UNNotificationContent) -> UNNotificationContent? {
        guard let place = BellPlace.ofThisCopy, let bell = (push.userInfo["bell"] as? String).flatMap({ Data(base64Encoded: $0) }) else { return nil }
        switch BellDesk(place).open(bell) {
        case .unknown:
            return nil
        case .other(let player, let badge):
            let content = UNMutableNotificationContent()
            content.body = String(localized: "New message for \(player)")
            show(badge, on: content)
            return content
        case .note(let note):
            if note.isRepeat { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [note.thread]) }
            return MessageNotification(note: note, pocket: place.pocket).content
        }
    }

    static func show(_ badge: Int?, on content: UNMutableNotificationContent) {
        guard let badge else {
            content.interruptionLevel = .passive
            content.userInfo[BellNote.quietKey] = ""
            return
        }
        content.badge = badge as NSNumber
        content.sound = .default
    }
}
