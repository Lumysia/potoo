import PotooAppModel
import PotooInterface
import PotooSystem
import SwiftUI
import UserNotifications

final class NoticeDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NoticeDelegate()

    private weak var app: AppModel?
    private var waiting: [Tap] = []

    private struct Tap: Sendable {
        var answer: NoticeAnswer
        var link: URL?
        var action: URL?
        var time: BackgroundTime
    }

    private enum Button: String {
        case reply, markRead = "mark-read", accept, join
    }

    func install() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(Set(NoticeKind.allCases.map(Self.category)))
    }

    func serve(_ app: AppModel) {
        self.app = app
        app.notices.wording = { $0.text }
        let taps = waiting
        waiting = []
        for tap in taps { Task { await self.take(tap) } }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let content = notification.request.content
        if content.categoryIdentifier == NoticeKind.unsent.rawValue { return [] }
        if content.categoryIdentifier == NoticeKind.call.rawValue, await shows(ringing: content.threadIdentifier) { return [.list, .sound] }
        return [.banner, .list, .sound]
    }

    /// Whether Potoo's window shows the call that rings, so a banner would say it twice.
    private func shows(ringing thread: String) -> Bool {
        guard let app, let call = app.callInBar, call.scope.callThread == thread else { return false }
        #if os(iOS)
        guard app.play.now?.isRunning != true else { return false }
        #endif
        return IncomingCallMark.isInFront
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let link = (info[AppNotification.linkKey] as? String).flatMap(URL.init(string:))
        let action = (info[AppNotification.actionKey] as? String).flatMap(URL.init(string:))
        let answer: NoticeAnswer? = switch response.actionIdentifier {
        case UNNotificationDefaultActionIdentifier: .open
        case Button.reply.rawValue: (response as? UNTextInputNotificationResponse).map { .reply($0.userText) }
        case Button.markRead.rawValue: .markRead
        case Button.accept.rawValue: .accept
        case Button.join.rawValue: .join
        default: nil
        }
        guard let answer else { return }
        await take(Tap(answer: answer, link: link, action: action, time: BackgroundTime("answer a notification")))
    }

    private func take(_ tap: Tap) async {
        guard let app else { return waiting.append(tap) }
        #if os(macOS)
        let overGame = false
        if !tap.answer.isDoneInBackground { await Self.showWindow() }
        #else
        let overGame = true
        #endif
        await app.answer(tap.answer, link: tap.link, action: tap.action, overGame: overGame)
        Task {
            if tap.answer.isDoneInBackground { await app.handingOver.finish() }
            tap.time.end()
        }
    }

    #if os(macOS)
    /// Potoo also runs without a window, and activating it opens none. Opening it again does, as a
    /// click in the Dock would.
    private static func showWindow() async {
        do {
            _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
        } catch {
            Log("notices").problem("step=window reason=\(Reason(error).logged)")
        }
    }
    #endif

    private static func category(_ kind: NoticeKind) -> UNNotificationCategory {
        let markRead = UNNotificationAction(identifier: Button.markRead.rawValue, title: String(localized: "Mark as Read"), options: [], icon: UNNotificationActionIcon(systemImageName: "checkmark.message"))
        let actions: [UNNotificationAction] = switch kind {
        case .message:
            [UNTextInputNotificationAction(identifier: Button.reply.rawValue, title: String(localized: "Reply"), options: [], icon: UNNotificationActionIcon(systemImageName: "arrowshape.turn.up.left"), textInputButtonTitle: String(localized: "Send"), textInputPlaceholder: String(localized: "Message")), markRead]
        case .invitation:
            [UNNotificationAction(identifier: Button.join.rawValue, title: String(localized: "Join"), options: .foreground, icon: UNNotificationActionIcon(systemImageName: "person.2.fill")), markRead]
        case .friendRequest:
            [UNNotificationAction(identifier: Button.accept.rawValue, title: String(localized: "Accept"), options: [], icon: UNNotificationActionIcon(systemImageName: "person.crop.circle.badge.checkmark"))]
        case .call, .unsent, .friendAccepted, .roomChat, .roomRequest, .comment, .groupAdded, .deviceRequest, .game, .security:
            []
        }
        return UNNotificationCategory(identifier: kind.rawValue, actions: actions, intentIdentifiers: [], options: [])
    }
}
