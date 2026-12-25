import PotooAppModel
import PotooInterface
import SwiftUI

extension RoomPhrase {
    var text: Text {
        switch self {
        case .ready: Text("I’m ready")
        case .oneMinute: Text("One minute")
        case .waitForMe: Text("Wait for me")
        case .goodGame: Text("Good game")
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
