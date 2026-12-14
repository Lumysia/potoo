import BurrowCore
import Foundation

/// A message with what the chat needs to draw it: where it sits in a run of messages by the same
/// sender, and which of the optional parts (sender name, picture, delivery status) it shows.
public struct Bubble: Hashable, Sendable {
    public enum Position: Hashable, Sendable {
        case single, first, middle, last
    }

    public let message: Message
    public let isMine: Bool
    public let position: Position
    public let showsSender: Bool
    public let showsAvatar: Bool
    public let showsStatus: Bool

    public var endsRun: Bool { position == .single || position == .last }
    public var startsRun: Bool { position == .single || position == .first }
}

public enum ConversationRow: Identifiable, Hashable, Sendable {
    public enum ID: Hashable, Sendable {
        case time(Date)
        case message(MessageID)
    }

    case timestamp(Date)
    case bubble(Bubble)

    public var id: ID {
        switch self {
        case .timestamp(let date): .time(date)
        case .bubble(let bubble): .message(bubble.message.id)
        }
    }
}

/// Turns a chat's messages into rows the way Messages shows them: a time heading at the start, on
/// a new day and after a pause; messages by one sender in a run with tight spacing; names and
/// pictures only in groups; delivery status only under the latest message sent.
public enum ConversationLayout {
    /// A pause this long puts a time heading before the next message.
    public static let pause: TimeInterval = 60 * 60

    public static func rows(for messages: [Message], me: PersonID, isGroup: Bool, calendar: Calendar = .current) -> [ConversationRow] {
        let latestSent = messages.lastIndex { $0.sender == me && $0.status != nil }
        var rows: [ConversationRow] = []
        for index in messages.indices {
            let message = messages[index]
            let previous = index > 0 ? messages[index - 1] : nil
            let next = index + 1 < messages.count ? messages[index + 1] : nil
            let headed = previous.map { startsNewStretch(message, after: $0, calendar: calendar) } ?? true
            if headed { rows.append(.timestamp(message.sentAt)) }
            let joinsPrevious = !headed && previous.map { sameRun(message, $0) } == true
            let nextHeaded = next.map { startsNewStretch($0, after: message, calendar: calendar) } ?? true
            let joinsNext = !nextHeaded && next.map { sameRun(message, $0) } == true
            let position: Bubble.Position = switch (joinsPrevious, joinsNext) {
            case (false, false): .single
            case (false, true): .first
            case (true, true): .middle
            case (true, false): .last
            }
            let isMine = message.sender == me
            let endsRun = position == .single || position == .last
            let startsRun = position == .single || position == .first
            rows.append(.bubble(Bubble(
                message: message,
                isMine: isMine,
                position: position,
                showsSender: isGroup && !isMine && startsRun,
                showsAvatar: isGroup && !isMine && endsRun,
                showsStatus: index == latestSent
            )))
        }
        return rows
    }

    private static func startsNewStretch(_ message: Message, after previous: Message, calendar: Calendar) -> Bool {
        message.sentAt.timeIntervalSince(previous.sentAt) >= pause || !calendar.isDate(message.sentAt, inSameDayAs: previous.sentAt)
    }

    private static func sameRun(_ message: Message, _ other: Message) -> Bool {
        message.sender == other.sender && !isCard(message) && !isCard(other)
    }

    private static func isCard(_ message: Message) -> Bool {
        if case .app = message.content { true } else { false }
    }
}
