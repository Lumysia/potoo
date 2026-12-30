package struct GameFocus: Sendable, Equatable {
    package enum Level: Int, Comparable, Sendable {
        case background
        case inactive
        case active

        package static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    package typealias Event = Int32

    package static let leftTheApp: Event = 1
    package static let isActive: Event = 3

    package private(set) var scene = Level.active
    package private(set) var suspended = false
    package private(set) var ended = false

    package init() {}

    package var level: Level { suspended ? .background : scene }

    package mutating func scene(_ event: Event) -> [Event] {
        guard let next = Self.level(after: event) else { return [] }
        return change { $0.scene = next }
    }

    package mutating func suspend(_ on: Bool) -> [Event] {
        change { $0.suspended = on }
    }

    package mutating func end() {
        ended = true
    }

    private mutating func change(_ apply: (inout GameFocus) -> Void) -> [Event] {
        let before = level
        apply(&self)
        return ended ? [] : Self.events(from: before, to: level)
    }

    static func level(after event: Event) -> Level? {
        switch event {
        case 0, 2: .inactive
        case leftTheApp: .background
        case isActive: .active
        default: nil
        }
    }

    static func events(from start: Level, to end: Level) -> [Event] {
        var events: [Event] = []
        var level = start
        while level < end {
            events.append(level == .background ? 2 : 3)
            level = Level(rawValue: level.rawValue + 1)!
        }
        while level > end {
            events.append(level == .active ? 0 : 1)
            level = Level(rawValue: level.rawValue - 1)!
        }
        return events
    }
}
