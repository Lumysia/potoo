import Foundation

/// How a searched value is stored in the game: a whole number of some size, or a decimal one.
public enum ValueKind: String, CaseIterable, Hashable, Codable, Sendable {
    case whole8
    case whole16
    case whole32
    case whole64
    case decimal32
    case decimal64

    public var isDecimal: Bool { self == .decimal32 || self == .decimal64 }
}

/// How a place's value must stand to count: against a value the player types, or against what
/// the place held when it last matched.
public enum ValueComparison: String, CaseIterable, Hashable, Codable, Sendable {
    case equal
    case notEqual
    case greater
    case less
    case increased
    case decreased
    case unchanged
    case changed

    /// Whether the player types the value to compare with; the others compare with the past.
    public var takesValue: Bool {
        switch self {
        case .equal, .notEqual, .greater, .less: true
        case .increased, .decreased, .unchanged, .changed: false
        }
    }

    /// The comparisons a new search can start with.
    public static let opening: [ValueComparison] = allCases.filter(\.takesValue)
}

/// Where a search stands.
public struct ValueSearchState: Hashable, Sendable {
    public var kind: ValueKind
    /// How many places matched.
    public var found: Int
    /// How many of them the engine holds on to. Fewer than `found` when there were too many to
    /// keep: the next step must then be a typed value, which looks everywhere again.
    public var kept: Int

    public init(kind: ValueKind, found: Int, kept: Int) {
        self.kind = kind
        self.found = found
        self.kept = kept
    }

    public var hasTooMany: Bool { kept < found }
}

/// One place in the game's memory that matched.
public struct FoundPlace: Hashable, Sendable, Identifiable {
    /// The engine's name for the place, valid while the session runs.
    public var id: String
    /// Whether the place is the same at every start of this build; false for memory the game
    /// hands out anew each time, where a saved cheat may point elsewhere after a restart.
    public var isFixed: Bool
    /// Its value when it last matched.
    public var matched: String
    /// Its value now; nil when the game has given that memory up.
    public var current: String?

    public init(id: String, isFixed: Bool, matched: String, current: String?) {
        self.id = id
        self.isFixed = isFixed
        self.matched = matched
        self.current = current
    }
}

/// A place the engine keeps writing a value to, until released or the game ends.
public struct HeldPlace: Hashable, Sendable, Identifiable {
    public var id: FoundPlace.ID
    public var kind: ValueKind
    public var value: String

    public init(id: FoundPlace.ID, kind: ValueKind, value: String) {
        self.id = id
        self.kind = kind
        self.value = value
    }
}

/// Finding a number the player sees in the running game and changing it: search every place
/// that holds the value, narrow the places down as it changes in the game, then write one, hold
/// one, or keep it as a cheat. Only the game's own data is ever read or written; the engine
/// decides what that is. Values travel as the text the player types and reads.
///
/// Throws `sessionEnded` once the game is gone, `valueInvalid` for text that is no number of the
/// kind, `tooManyPlaces` for a comparison with the past when the search kept no places,
/// `placeGone` when the game no longer has the place, and `busy` when no more places can be held.
public protocol ValueSearch: Sendable {
    /// The search in progress, which outlives the page that started it; nil when there is none.
    func state() async throws(Reason) -> ValueSearchState?
    /// Starts a search over all of the game's data, forgetting the last one.
    func search(_ kind: ValueKind, _ comparison: ValueComparison, value: String) async throws(Reason) -> ValueSearchState
    /// Keeps the places that still match. `value` is read only when the comparison takes one.
    func narrow(_ comparison: ValueComparison, value: String) async throws(Reason) -> ValueSearchState
    /// Some of the kept places, in a fixed order, with their values now.
    func places(from first: Int, count: Int) async throws(Reason) -> [FoundPlace]
    /// Forgets the search.
    func reset() async throws(Reason)
    /// Writes a value to a place once.
    func write(_ value: String, as kind: ValueKind, to place: FoundPlace.ID) async throws(Reason)
    /// Writes a value to a place now and keeps it there.
    func hold(_ value: String, as kind: ValueKind, at place: FoundPlace.ID) async throws(Reason)
    func release(_ place: FoundPlace.ID) async throws(Reason)
    func held() async throws(Reason) -> [HeldPlace]
    /// The code of a cheat that keeps the value at the place, in the form the game's cheats are
    /// written in.
    func cheatCode(holding value: String, as kind: ValueKind, at place: FoundPlace.ID) throws(Reason) -> String
}
