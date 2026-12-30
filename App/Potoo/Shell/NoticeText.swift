import BurrowCore
import PotooAppModel
import PotooBell
import PotooInterface
import SwiftUI

extension Notice {
    var text: NoticeText {
        switch self {
        case .message(let message, let chat, let sender):
            NoticeText(title: chat.text, subtitle: sender?.text, body: message.preview)
        case .unsent(let chat?):
            NoticeText(title: String(localized: "Not Sent Yet"), body: String(localized: "Open Potoo so your message to \(chat.text) can be sent."))
        case .unsent(nil):
            NoticeText(title: String(localized: "Not Sent Yet"), body: String(localized: "Open Potoo so your messages can be sent."))
        case .invitation(let pass, _, let chat, let sender):
            NoticeText(title: sender.text, subtitle: chat.isPerson ? nil : chat.text, body: String(localized: "Invites you to play \(pass.gameName)."))
        case .call(let chat, let caller, let isMissed):
            NoticeText(title: chat.text, subtitle: caller?.text, body: isMissed ? String(localized: "Missed call") : String(localized: "Is calling you."))
        case .friendRequest(let name):
            NoticeText(title: String(localized: "Friend Request"), body: String(localized: "\(name.text) wants to be your friend."))
        case .friendAccepted(let name):
            NoticeText(title: String(localized: "New Friend"), body: String(localized: "\(name.text) accepted your friend request."))
        case .roomLine(let line, let game):
            NoticeText(title: line.author.name, subtitle: game.isEmpty ? nil : String(localized: "Room chat in \(game)"), body: line.saidText)
        case .comment(let comment, let author, let isReply):
            NoticeText(title: author.text, subtitle: isReply ? String(localized: "Replied to your comment") : String(localized: "Commented on your post"), body: MessageGist(.text(comment.text), mediaTypes: comment.attachments.map(\.mediaType)).text)
        case .groupAdded(let group, let person):
            NoticeText(title: group, body: String(localized: "\(person.text) added you to this group."))
        case .deviceRequest(""):
            NoticeText(title: String(localized: "Waiting for Approval"), body: String(localized: "A device wants to join your devices."))
        case .deviceRequest(let name):
            NoticeText(title: String(localized: "Waiting for Approval"), body: String(localized: "\(name) wants to join your devices."))
        case .roomRequest(let game):
            NoticeText(title: String(localized: "Someone asks to join"), body: game)
        case .security(let notice): notice.text
        case .game(let name, .ready):
            NoticeText(title: name, body: String(localized: "Ready to play."))
        case .game(let name, .failed):
            NoticeText(title: name, body: String(localized: "Getting the game ready stopped. Open it to see why and try again."))
        case .game(let name, .update):
            NoticeText(title: name, body: String(localized: "An update is available."))
        }
    }
}

private extension SecurityNotice {
    var text: NoticeText {
        switch self {
        case .friendIdentity(let name):
            NoticeText(title: name.text, body: String(localized: "This person’s identity changed. Compare the safety code with them before you trust it."))
        case .ownIdentity:
            NoticeText(title: String(localized: "Security Warning"), body: String(localized: "Your identity was replaced twice. Someone else may have your recovery phrase."))
        case .copiedDevice(""):
            NoticeText(title: String(localized: "Security Warning"), body: String(localized: "One of your devices may have been copied. Remove it from your devices, then add it again."))
        case .copiedDevice(let name):
            NoticeText(title: String(localized: "Security Warning"), body: String(localized: "\(name) may have been copied. Remove it from your devices, then add it again."))
        case .addedDevice(""):
            NoticeText(title: String(localized: "New Device"), body: String(localized: "A device joined your devices. If you didn’t add it, remove it on your main device."))
        case .addedDevice(let name):
            NoticeText(title: String(localized: "New Device"), body: String(localized: "\(name) joined your devices. If you didn’t add it, remove it on your main device."))
        }
    }
}

private extension ChatTitle {
    var isPerson: Bool {
        if case .person = self { true } else { false }
    }
}

private extension RoomLine {
    var saidText: String {
        switch body {
        case .text(let text): text
        case .joined, .left: ""
        }
    }
}
