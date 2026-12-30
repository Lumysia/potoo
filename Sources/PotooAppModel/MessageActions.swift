import BurrowCore
import Foundation

public struct MessageActions: Equatable, Sendable {
    public let canReply: Bool
    public let copyText: String?
    public let canEdit: Bool
    public let canUnsend: Bool
    public let canForward: Bool
    public let canSave: Bool
    public let hasAttachments: Bool

    public init(_ message: Message, me: PersonID) {
        let live = message.content != .retracted
        let hasMedia = message.isWritten && !message.attachments.isEmpty
        let mine = message.sender == me
        var text: String?
        if case .text(let value) = message.content, !value.isEmpty { text = value }
        canReply = live
        copyText = text
        canEdit = mine && text != nil && message.attachments.isEmpty
        canUnsend = mine && live
        canForward = text != nil || hasMedia
        canSave = canForward && message.id.scope != .own
        hasAttachments = hasMedia
    }
}

extension Message {
    /// Whether a person wrote it. An app's message, such as an invitation or a mod, means something only from its sender.
    var isWritten: Bool {
        if case .text = content { true } else { false }
    }
}

public enum ComposerMode: Equatable, Sendable {
    case message
    case reply(Message)
    case edit(Message)

    public var replyTarget: MessageID? {
        if case .reply(let message) = self { message.id } else { nil }
    }

    public var editTarget: MessageID? {
        if case .edit(let message) = self { message.id } else { nil }
    }
}
