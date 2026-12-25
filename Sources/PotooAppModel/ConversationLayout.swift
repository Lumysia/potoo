import BurrowCore
import Foundation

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

public enum ConversationLayout {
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
        message.sender == other.sender && !standsAlone(message) && !standsAlone(other)
    }

    private static func standsAlone(_ message: Message) -> Bool {
        switch message.content {
        case .app, .retracted: true
        default: false
        }
    }
}
