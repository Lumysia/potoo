import Foundation

/// A line sent with one tap. It travels as its name, so everyone reads it in their own language.
public enum RoomPhrase: String, Codable, CaseIterable, Hashable, Sendable {
    case ready
    case oneMinute = "one-minute"
    case waitForMe = "wait-for-me"
    case goodGame = "good-game"
}

/// One line of a room's chat as this device shows it.
public struct RoomLine: Identifiable, Hashable, Sendable {
    /// Who said it, as they sat in the room then; it still reads after they left.
    public struct Author: Codable, Hashable, Sendable {
        public var person: PersonRef
        public var device: DeviceRef
        /// The seat's name, for people the reader has no better name for.
        public var name: String

        public init(person: PersonRef, device: DeviceRef, name: String) {
            self.person = person
            self.device = device
            self.name = name
        }

        public init(_ seat: Seat) {
            self.init(person: seat.person, device: seat.device, name: seat.name)
        }
    }

    public enum Body: Codable, Hashable, Sendable {
        case text(String)
        case phrase(RoomPhrase)
        case joined
        case left

        public static let textBytes = 4096

        /// Whether someone said it, rather than the room noting who came and went.
        public var isSaid: Bool {
            switch self {
            case .text, .phrase: true
            case .joined, .left: false
            }
        }

        /// What a person may say: text without space around it, not empty (`malformed`) and
        /// within `textBytes` (`tooLarge`).
        public func sayable() throws(Reason) -> Body {
            guard isSaid else { throw .malformed }
            guard case .text(let text) = self else { return self }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw .malformed }
            guard trimmed.utf8.count <= Self.textBytes else { throw .tooLarge }
            return .text(trimmed)
        }
    }

    public enum Delivery: Hashable, Sendable {
        case sending
        case sent
        /// The host didn't take it; `Rooms.sayAgain` tries once more.
        case failed
    }

    public var id: UUID
    public var author: Author
    public var body: Body
    public var sent: Date
    public var isMine: Bool
    public var delivery: Delivery

    public init(id: UUID, author: Author, body: Body, sent: Date, isMine: Bool, delivery: Delivery) {
        self.id = id
        self.author = author
        self.body = body
        self.sent = sent
        self.isMine = isMine
        self.delivery = delivery
    }
}

/// A room's chat as this device reads it, oldest first. It lives in the memory of the devices in
/// the room and is gone with the room.
public struct RoomChat: Hashable, Sendable {
    public var lines: [RoomLine]
    /// What others said since this device came in, last spoke or last read.
    public var unread: Int

    public init(lines: [RoomLine] = [], unread: Int = 0) {
        self.lines = lines
        self.unread = unread
    }
}

/// A line as the host took it. The host numbers every line, and the numbers are the order.
public struct SaidLine: Codable, Hashable, Sendable {
    public var number: Int
    public var id: UUID
    public var author: RoomLine.Author
    public var body: RoomLine.Body
    public var sent: Date

    public init(number: Int, id: UUID, author: RoomLine.Author, body: RoomLine.Body, sent: Date) {
        self.number = number
        self.id = id
        self.author = author
        self.body = body
        self.sent = sent
    }
}

/// The rules of a room's chat, the same on every device in it: the host adds lines, members take
/// them in any order and as often as they come, and each device keeps what it has read and what
/// the host hasn't taken yet.
public struct RoomChatLog: Sendable {
    public struct Unsent: Hashable, Sendable {
        public var id: UUID
        public var body: RoomLine.Body
        public var sent: Date
        public var attempt = 1
        public var failed = false
    }

    public static let keptLines = 200
    /// How much one device may say within `burstTime` before the host stops taking its lines.
    public static let burstLines = 20
    public static let burstTime: TimeInterval = 10

    public private(set) var said: [SaidLine] = []
    private var unsent: [Unsent] = []
    private var newest = 0
    private var read = 0

    public init() {}

    /// The host takes a line. A line it already has is returned as it stands, so sending one
    /// again never says it twice; nil when the author says too much at once.
    public mutating func add(_ body: RoomLine.Body, id: UUID = UUID(), by author: RoomLine.Author, at now: Date = Date()) -> SaidLine? {
        if let known = said.first(where: { $0.id == id }) { return known.author.device == author.device ? known : nil }
        if body.isSaid {
            let recent = said.count { $0.body.isSaid && $0.author.device == author.device && now.timeIntervalSince($0.sent) < Self.burstTime }
            guard recent < Self.burstLines else { return nil }
        }
        newest += 1
        let line = SaidLine(number: newest, id: id, author: author, body: body, sent: now)
        said.append(line)
        trim()
        return line
    }

    /// A member takes a line from the host; false when there is nothing new in it.
    public mutating func take(_ line: SaidLine) -> Bool {
        let waited = unsent.contains { $0.id == line.id }
        unsent.removeAll { $0.id == line.id }
        let isKept = said.contains { $0.number == line.number || $0.id == line.id }
        let isTrimmed = said.count >= Self.keptLines && line.number < said[0].number
        guard !isKept, !isTrimmed else { return waited }
        said.insert(line, at: said.firstIndex { $0.number > line.number } ?? said.endIndex)
        trim()
        return true
    }

    public mutating func queue(_ body: RoomLine.Body, at now: Date = Date()) -> Unsent {
        let line = Unsent(id: UUID(), body: body, sent: now)
        unsent.append(line)
        return line
    }

    public mutating func queueAgain(_ id: UUID) -> Unsent? {
        guard let index = unsent.firstIndex(where: { $0.id == id && $0.failed }) else { return nil }
        unsent[index].failed = false
        unsent[index].attempt += 1
        return unsent[index]
    }

    /// Marks one attempt as failed; false when the line went through or is being tried again.
    public mutating func fail(_ line: Unsent) -> Bool {
        guard let index = unsent.firstIndex(where: { $0.id == line.id && $0.attempt == line.attempt && !$0.failed }) else { return false }
        unsent[index].failed = true
        return true
    }

    public mutating func markRead() -> Bool {
        guard let last = said.last?.number, last > read else { return false }
        read = last
        return true
    }

    public func chat(as me: RoomLine.Author?, hiding blocked: Set<PersonRef> = []) -> RoomChat {
        let shown = said.filter { !blocked.contains($0.author.person) }
        let isMine = { (line: SaidLine) in line.author.device == me?.device && line.author.person == me?.person }
        let seen = max(read, shown.last(where: isMine)?.number ?? 0)
        let taken = shown.map { RoomLine(id: $0.id, author: $0.author, body: $0.body, sent: $0.sent, isMine: isMine($0), delivery: .sent) }
        let waiting = me.map { me in
            unsent.map { RoomLine(id: $0.id, author: me, body: $0.body, sent: $0.sent, isMine: true, delivery: $0.failed ? .failed : .sending) }
        }
        return RoomChat(lines: taken + (waiting ?? []), unread: shown.count { $0.number > seen && $0.body.isSaid })
    }

    private mutating func trim() {
        if said.count > Self.keptLines { said.removeFirst(said.count - Self.keptLines) }
    }
}
