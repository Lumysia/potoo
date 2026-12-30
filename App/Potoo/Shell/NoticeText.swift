import BurrowCore
import PotooAppModel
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
        case .invitation(let pass, let chat, let sender):
            NoticeText(title: sender.text, subtitle: chat.isPerson ? nil : chat.text, body: String(localized: "Invites you to play \(pass.gameName)."))
        case .call(let chat, let caller, let isMissed):
            NoticeText(title: chat.text, subtitle: caller?.text, body: isMissed ? String(localized: "Missed call") : String(localized: "Is calling you."))
        case .friendRequest(let name):
            NoticeText(title: String(localized: "Friend Request"), body: String(localized: "\(name.text) wants to be your friend."))
        case .friendAccepted(let name):
            NoticeText(title: String(localized: "New Friend"), body: String(localized: "\(name.text) accepted your friend request."))
        case .roomLine(let line, let game):
            NoticeText(title: line.author.name, subtitle: game.isEmpty ? nil : String(localized: "Room chat in \(game)"), body: line.saidText)
        case .game(let name, .ready):
            NoticeText(title: name, body: String(localized: "Ready to play."))
        case .game(let name, .failed):
            NoticeText(title: name, body: String(localized: "Getting the game ready stopped. Open it to see why and try again."))
        case .game(let name, .update):
            NoticeText(title: name, body: String(localized: "An update is available."))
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
