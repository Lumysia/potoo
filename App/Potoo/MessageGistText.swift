import Foundation
import PotooBell

extension MessageGist {
    var text: String {
        switch self {
        case .text(let text): text
        case .image: String(localized: "Photo")
        case .video: String(localized: "Video")
        case .file: String(localized: "File")
        case .attachments(let count): String(localized: "\(count) attachments")
        case .invitation: String(localized: "Invitation to play")
        case .mod: String(localized: "Mod")
        case .call: String(localized: "Voice call")
        case .withdrawn: String(localized: "Message withdrawn")
        case .unknown: String(localized: "Something this version of Potoo can’t show")
        case .unsaid: String(localized: "New message")
        }
    }
}
