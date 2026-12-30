import Foundation
import LiveCommunicationKit
import PotooBell
import PotooInterface
import Synchronization
import UserNotifications

/// Runs for each push while Potoo is closed: opens the bell and turns the push into the message.
/// It reads the shared folder and the keychain, and goes nowhere near the network or Burrow's store.
final class NotificationService: UNNotificationServiceExtension {
    private var answer: Answer?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        let place = BellPlace.ofThisCopy
        let original = request.content
        guard let place, let (content, note) = Self.content(for: original, in: place) else { return contentHandler(original) }
        guard let note else { return contentHandler(content) }
        if note.tellsNothing, place.pocket.mayHide { return contentHandler(UNNotificationContent()) }
        guard let call = note.call else { return contentHandler(content) }
        let answer = Answer(give: contentHandler) { MessageNotification(note: BellDesk(place).refused(note), pocket: place.pocket).content }
        self.answer = answer
        Task {
            guard await NotificationService.report(call) else { return answer.show() }
            place.pocket.learnToHide()
            answer.hide()
        }
    }

    override func serviceExtensionTimeWillExpire() { answer?.show() }

    private static func content(for push: UNNotificationContent, in place: BellPlace) -> (UNNotificationContent, BellNote?)? {
        guard let bell = (push.userInfo["bell"] as? String).flatMap({ Data(base64Encoded: $0) }) else { return nil }
        switch BellDesk(place).open(bell) {
        case .unknown:
            return nil
        case .other(let player, let badge):
            let content = UNMutableNotificationContent()
            content.body = String(localized: "New message for \(player)")
            show(badge, on: content)
            return (content, nil)
        case .note(let note):
            if note.isRepeat, !note.tellsNothing { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [note.thread]) }
            return (MessageNotification(note: note, pocket: place.pocket).content, note)
        }
    }

    /// Has the system start Potoo and ring. It takes this only from a copy that may hide pushes
    /// (`com.apple.developer.usernotifications.filtering`); any other shows the notification.
    private static func report(_ call: SystemCall) async -> Bool {
        do {
            try await ConversationManager.reportNewIncomingVoIPPushPayload(try call.payload())
            return true
        } catch {
            return false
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

/// The system's own answer block. It takes one answer, from whichever thread is first.
private final class Answer: @unchecked Sendable {
    private let give: (UNNotificationContent) -> Void
    private let fallback: () -> UNNotificationContent
    private let isGiven = Mutex(false)

    init(give: @escaping (UNNotificationContent) -> Void, fallback: @escaping () -> UNNotificationContent) {
        self.give = give
        self.fallback = fallback
    }

    /// Only the one that is first makes the fallback, which tells the app that it was shown.
    func show() { answer(with: fallback) }

    func hide() { answer { UNNotificationContent() } }

    private func answer(with content: () -> UNNotificationContent) {
        let isFirst = isGiven.withLock { isGiven in
            defer { isGiven = true }
            return !isGiven
        }
        if isFirst { give(content()) }
    }
}
