import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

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

    var preview: String {
        switch content {
        case .text(let text): text.isEmpty ? attachmentSummary : text
        case .retracted: String(localized: "Message withdrawn")
        case .app(let payload):
            switch payload.kind.rawValue {
            case RoomInvite.descriptor.name: String(localized: "Invitation to play")
            case WorkshopEntry.descriptor.name: String(localized: "Mod")
            default: String(localized: "Something this version of Potoo can’t show")
            }
        }
    }

    private var attachmentSummary: String {
        guard let first = attachments.first else { return "" }
        if attachments.count > 1 { return String(localized: "\(attachments.count) attachments") }
        switch MediaKind(mediaType: first.mediaType) {
        case .image: return String(localized: "Photo")
        case .video: return String(localized: "Video")
        case .other: return String(localized: "File")
        }
    }
}
