/// The focus a game framework is told, made of its window scene's lifecycle and the app's overlay.
/// An overlay that suspends the game takes it to the background the way leaving the app does, the
/// path the engine already keeps saves and graphics safe on; the scene's own changes underneath
/// wait until the overlay goes.
struct GameFocus: Sendable, Equatable {
    enum Level: Int, Comparable, Sendable {
        case background
        case inactive
        case active

        static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// The framework's lifecycle events: 0 will resign active, 1 entered the background,
    /// 2 will enter the foreground, 3 became active.
    typealias Event = Int32

    private(set) var scene = Level.active
    private(set) var suspended = false
    private(set) var ended = false

    var level: Level { suspended ? .background : scene }

    /// Takes a scene lifecycle event and returns the events the framework must get for it.
    mutating func scene(_ event: Event) -> [Event] {
        guard let next = Self.level(after: event) else { return [] }
        return change { $0.scene = next }
    }

    mutating func suspend(_ on: Bool) -> [Event] {
        change { $0.suspended = on }
    }

    /// An ending game gets no more events, so nothing wakes it while it goes.
    mutating func end() {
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
        case 1: .background
        case 3: .active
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
