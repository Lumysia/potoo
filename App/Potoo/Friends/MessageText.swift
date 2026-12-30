import BurrowCore
import PotooAppModel
import PotooBell
import PotooInterface
import SwiftUI

extension ChatTitle {
    var text: String {
        switch self {
        case .saved: String(localized: "Saved Messages")
        case .person(let name): name.text
        case .group(let name), .leftGroup(let name): name
        case .unknownGroup: String(localized: "Group")
        }
    }
}

extension Message {
    var text: String? {
        if case .text(let text) = content { text } else { nil }
    }

    var preview: String { MessageGist(content, mediaTypes: attachments.map(\.mediaType)).text }
}
