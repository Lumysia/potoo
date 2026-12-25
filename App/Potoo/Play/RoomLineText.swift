import PotooAppModel
import PotooInterface
import SwiftUI

extension RoomLine {
    var said: Text? {
        switch body {
        case .text(let text): Text(verbatim: text)
        case .joined, .left: nil
        }
    }

    func speaker(in app: AppModel) -> Text {
        isMine ? Text("You") : Text(verbatim: PersonNameText.name(of: author.person, fallback: author.name, in: app))
    }
}
