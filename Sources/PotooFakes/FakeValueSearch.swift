import Foundation
import PotooInterface

/// A game's memory as a handful of named numbers, searched the way an engine's value search
/// searches the real thing: places are kept with the value they last matched, and at most
/// `keeps` of them.
public actor FakeValueSearch: ValueSearch {
    private struct Kept {
        var id: String
        var matched: Double
    }

    private var memory: [String: Double]
    private var kind: ValueKind?
    private var kept: [Kept] = []
    private var found = 0
    private var holds: [String: HeldPlace] = [:]
    private let keeps: Int
    private var ended = false

    public init(memory: [String: Double] = FakeSamples.memory, keeps: Int = 1000) {
        self.memory = memory
        self.keeps = keeps
    }

    /// The game changes a value, as play does; a held place takes its value back at the next frame.
    public func set(_ place: String, to value: Double?) {
        memory[place] = value
        for hold in holds.values where memory[hold.id] != nil {
            memory[hold.id] = Double(hold.value)
        }
    }

    public func value(at place: String) -> Double? { memory[place] }

    public func end() { ended = true }

    public func state() async throws(Reason) -> ValueSearchState? {
        try running()
        return kind.map { ValueSearchState(kind: $0, found: found, kept: kept.count) }
    }

    public func search(_ kind: ValueKind, _ comparison: ValueComparison, value: String) async throws(Reason) -> ValueSearchState {
        try running()
        guard comparison.takesValue else { throw Reason.unsupported.with(["comparison": comparison.rawValue]) }
        let wanted = try number(value, as: kind)
        self.kind = kind
        return everywhere(comparison, wanted, kind: kind)
    }

    public func narrow(_ comparison: ValueComparison, value: String) async throws(Reason) -> ValueSearchState {
        try running()
        guard let kind else { throw Reason.notFound }
        let wanted = comparison.takesValue ? try number(value, as: kind) : 0
        if kept.count < found {
            guard comparison.takesValue else { throw Reason.tooManyPlaces }
            return everywhere(comparison, wanted, kind: kind)
        }
        kept = kept.compactMap { place in
            guard let now = memory[place.id], Self.matches(now, comparison, comparison.takesValue ? wanted : place.matched) else { return nil }
            return Kept(id: place.id, matched: now)
        }
        found = kept.count
        return ValueSearchState(kind: kind, found: found, kept: kept.count)
    }

    public func places(from first: Int, count: Int) async throws(Reason) -> [FoundPlace] {
        try running()
        guard let kind else { return [] }
        return kept.dropFirst(first).prefix(count).map { place in
            FoundPlace(id: place.id, isFixed: place.id.hasPrefix("fixed"), matched: Self.text(place.matched, kind), current: memory[place.id].map { Self.text($0, kind) })
        }
    }

    public func reset() async throws(Reason) {
        try running()
        kind = nil
        kept = []
        found = 0
    }

    public func write(_ value: String, as kind: ValueKind, to place: FoundPlace.ID) async throws(Reason) {
        try running()
        let number = try number(value, as: kind)
        guard memory[place] != nil else { throw Reason.placeGone }
        memory[place] = number
    }

    public func hold(_ value: String, as kind: ValueKind, at place: FoundPlace.ID) async throws(Reason) {
        try await write(value, as: kind, to: place)
        holds[place] = HeldPlace(id: place, kind: kind, value: Self.text(try number(value, as: kind), kind))
    }

    public func release(_ place: FoundPlace.ID) async throws(Reason) {
        try running()
        holds[place] = nil
    }

    public func held() async throws(Reason) -> [HeldPlace] {
        try running()
        return holds.values.sorted { $0.id < $1.id }
    }

    public nonisolated func cheatCode(holding value: String, as kind: ValueKind, at place: FoundPlace.ID) throws(Reason) -> String {
        guard let number = Double(value) else { throw Reason.valueInvalid }
        let digits = String(UInt32(truncatingIfNeeded: Int64(number)), radix: 16, uppercase: true)
        return "04000000 00000100 " + String(repeating: "0", count: 8 - digits.count) + digits
    }

    private func running() throws(Reason) {
        if ended { throw Reason.sessionEnded }
    }

    private func number(_ text: String, as kind: ValueKind) throws(Reason) -> Double {
        guard let number = Double(text), kind.isDecimal || number == number.rounded() else { throw Reason.valueInvalid }
        return number
    }

    private func everywhere(_ comparison: ValueComparison, _ wanted: Double, kind: ValueKind) -> ValueSearchState {
        let matching = memory.filter { Self.matches($0.value, comparison, wanted) }.sorted { $0.key < $1.key }
        found = matching.count
        kept = matching.count > keeps ? [] : matching.map { Kept(id: $0.key, matched: $0.value) }
        return ValueSearchState(kind: kind, found: found, kept: kept.count)
    }

    private static func matches(_ now: Double, _ comparison: ValueComparison, _ other: Double) -> Bool {
        switch comparison {
        case .equal, .unchanged: now == other
        case .notEqual, .changed: now != other
        case .greater, .increased: now > other
        case .less, .decreased: now < other
        }
    }

    private static func text(_ number: Double, _ kind: ValueKind) -> String {
        kind.isDecimal ? "\(number)" : String(Int64(number))
    }
}
