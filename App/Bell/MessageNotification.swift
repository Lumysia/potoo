import Intents
import PotooBell
import PotooInterface
import UserNotifications

/// A message with its sender's name and picture, as the system shows messages.
struct MessageNotification {
    let note: BellNote
    let pocket: BellPocket

    var content: UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = note.sender.name
        if note.isInGroup { content.subtitle = groupName }
        content.body = text
        content.threadIdentifier = note.thread
        content.categoryIdentifier = note.kind.rawValue
        content.userInfo = [AppNotification.linkKey: note.link?.absoluteString, AppNotification.actionKey: note.action?.absoluteString].compactMapValues { $0 }
        NotificationService.show(note.badge, on: content)
        if note.call != nil { content.sound = .defaultRingtone }
        return (try? content.updating(from: intent)) ?? content
    }

    private var groupName: String { note.group?.name ?? String(localized: "Group") }

    private var text: String {
        if note.call != nil { return String(localized: "Is calling you.") }
        if note.isMissedCall { return String(localized: "Missed call") }
        if let game = note.game { return String(localized: "Invites you to play \(game).") }
        return note.isCut ? note.gist.text + "…" : note.gist.text
    }

    private var intent: INSendMessageIntent {
        let id = note.sender.id.description
        let sender = INPerson(
            personHandle: INPersonHandle(value: id, type: .unknown), nameComponents: nil, displayName: note.sender.name,
            image: image(note.sender.picture), contactIdentifier: nil, customIdentifier: id
        )
        let intent = INSendMessageIntent(
            recipients: nil, outgoingMessageType: .outgoingMessageText, content: nil,
            speakableGroupName: note.isInGroup ? INSpeakableString(spokenPhrase: groupName) : nil,
            conversationIdentifier: note.thread, serviceName: nil, sender: sender, attachments: nil
        )
        if note.isInGroup, let picture = image(note.group?.picture) { intent.setImage(picture, forParameterNamed: \.speakableGroupName) }
        return intent
    }

    private func image(_ name: String?) -> INImage? {
        name.flatMap(pocket.picture).map(INImage.init(imageData:))
    }
}
