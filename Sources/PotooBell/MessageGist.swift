import BurrowCore
import Foundation
import PotooInterface

/// What one line about a message says, in the chat list as in a notification.
public enum MessageGist: Hashable, Sendable {
    case text(String)
    case image
    case video
    case file
    case attachments(Int)
    case invitation
    case mod
    case call
    case withdrawn
    case unknown
    /// Too large for the bell that told of it.
    case unsaid

    public init(_ content: MessageContent, mediaTypes: [String]) {
        switch content {
        case .text(let text):
            if !text.isEmpty || mediaTypes.isEmpty {
                self = .text(text)
            } else if mediaTypes.count > 1 {
                self = .attachments(mediaTypes.count)
            } else {
                self = switch MediaKind(mediaType: mediaTypes[0]) {
                case .image: .image
                case .video: .video
                case .other: .file
                }
            }
        case .retracted: self = .withdrawn
        case .app(let payload):
            self = switch payload.kind.rawValue {
            case RoomInvite.descriptor.name: .invitation
            case WorkshopEntry.descriptor.name: .mod
            case CallStart.kind.rawValue: .call
            default: .unknown
            }
        }
    }
}

public enum MediaKind: Hashable, Sendable {
    case image
    case video
    case other

    public init(mediaType: String) {
        if mediaType.hasPrefix("image/") {
            self = .image
        } else if mediaType.hasPrefix("video/") {
            self = .video
        } else {
            self = .other
        }
    }
}

extension MessageContent {
    /// The room this message invites to, if that is what it does.
    public var invitation: RoomPass? {
        guard case .app(let payload) = self, payload.kind.rawValue == RoomInvite.descriptor.name else { return nil }
        return (try? RoomInvite.decoded(from: payload.bytes, version: payload.version))?.pass
    }
}
