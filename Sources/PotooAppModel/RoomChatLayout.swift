import Foundation
import PotooInterface

public struct RoomLineRow: Identifiable, Hashable, Sendable {
    public let line: RoomLine
    public let startsRun: Bool
    public let endsRun: Bool

    public var id: UUID { line.id }
}

public enum RoomChatLayout {
    public static let pause: TimeInterval = 5 * 60

    public static func rows(for lines: [RoomLine]) -> [RoomLineRow] {
        lines.indices.map { index in
            let line = lines[index]
            let joinsPrevious = index > lines.startIndex && sameRun(line, lines[index - 1])
            let joinsNext = index + 1 < lines.endIndex && sameRun(line, lines[index + 1])
            return RoomLineRow(line: line, startsRun: !joinsPrevious, endsRun: !joinsNext)
        }
    }

    private static func sameRun(_ line: RoomLine, _ other: RoomLine) -> Bool {
        line.body.isSaid && other.body.isSaid
            && line.author.person == other.author.person
            && line.author.device == other.author.device
            && abs(line.sent.timeIntervalSince(other.sent)) < pause
    }
}
