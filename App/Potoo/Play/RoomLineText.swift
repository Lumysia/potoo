import PotooAppModel
import PotooInterface
import SwiftUI

extension RoomPhrase {
    var text: Text { Text(verbatim: said) }

    var said: String {
        switch self {
        case .ready: String(localized: "I’m ready")
        case .oneMinute: String(localized: "One minute")
        case .waitForMe: String(localized: "Wait for me")
        case .goodGame: String(localized: "Good game")
        }
    }
}

extension RoomLine {
    var said: Text? {
        switch body {
        case .text(let text): Text(verbatim: text)
        case .phrase(let phrase): phrase.text
        case .joined, .left: nil
        }
    }

    func speaker(in app: AppModel) -> Text {
        isMine ? Text("You") : Text(verbatim: PersonNameText.name(of: author.person, fallback: author.name, in: app))
    }
}
