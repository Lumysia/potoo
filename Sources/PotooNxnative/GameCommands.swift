import Foundation
import PotooInterface

/// The engine's value search, spoken in the text lines a running game answers. `ask` carries one
/// request to the game and brings back its answer, nil when the game is gone.
struct GameValueSearch: ValueSearch {
    let ask: @Sendable (String) async -> String?

    /// Whether the running game answers these lines at all.
    static func isSpoken(by ask: @Sendable (String) async -> String?) async -> Bool {
        await ask("hello")?.hasPrefix("ok \(GameLines.interface) ") ?? false
    }

    func state() async throws(Reason) -> ValueSearchState? {
        let words = try await answer("scan state")
        guard words.count == 3, words[0] != "none" else { return nil }
        return try GameLines.state(words, kind: GameLines.kind(of: words[0]))
    }

    func search(_ kind: ValueKind, _ comparison: ValueComparison, value: String) async throws(Reason) -> ValueSearchState {
        guard comparison.takesValue else { throw Reason.unsupported.with(["comparison": comparison.rawValue]) }
        let typed = try GameLines.Typed(value, as: kind)
        return try GameLines.result(await answer("scan first \(typed.type) \(GameLines.word(comparison)) \(typed.operand(for: comparison))"), kind: kind)
    }

    func narrow(_ comparison: ValueComparison, value: String) async throws(Reason) -> ValueSearchState {
        let words = try await answer("scan state")
        guard words.count == 3, words[0] != "none" else { throw Reason.notFound }
        let kind = try GameLines.kind(of: words[0])
        guard comparison.takesValue else { return try GameLines.result(await answer("scan next \(GameLines.word(comparison))"), kind: kind) }
        let typed = try GameLines.Typed(value, as: kind)
        return try GameLines.result(await answer("scan next \(GameLines.word(comparison)) \(typed.operand(for: comparison))"), kind: kind)
    }

    func places(from first: Int, count: Int) async throws(Reason) -> [FoundPlace] {
        let state = try await answer("scan state")
        guard state.count == 3, state[0] != "none" else { return [] }
        let kind = try GameLines.kind(of: state[0])
        return try await lines("scan list \(max(0, first)) \(max(0, count))").map { line throws(Reason) in try GameLines.place(line, kind: kind) }
    }

    func reset() async throws(Reason) {
        _ = try await answer("scan reset")
    }

    func write(_ value: String, as kind: ValueKind, to place: FoundPlace.ID) async throws(Reason) {
        let typed = try GameLines.Typed(value, as: kind)
        _ = try await answer("write \(typed.type) \(try GameLines.address(place)) \(typed.value)")
    }

    func hold(_ value: String, as kind: ValueKind, at place: FoundPlace.ID) async throws(Reason) {
        let typed = try GameLines.Typed(value, as: kind)
        _ = try await answer("hold \(typed.type) \(try GameLines.address(place)) \(typed.value)")
    }

    func release(_ place: FoundPlace.ID) async throws(Reason) {
        _ = try await answer("release \(try GameLines.address(place))")
    }

    func held() async throws(Reason) -> [HeldPlace] {
        try await lines("holds").map { line throws(Reason) in try GameLines.held(line) }
    }

    func cheatCode(holding value: String, as kind: ValueKind, at place: FoundPlace.ID) throws(Reason) -> String {
        try GameLines.cheatCode(GameLines.Typed(value, as: kind), at: place)
    }

    private func answer(_ request: String) async throws(Reason) -> [Substring] {
        guard let reply = await ask(request) else { throw Reason.sessionEnded }
        return try GameLines.first(of: reply)
    }

    private func lines(_ request: String) async throws(Reason) -> [Substring] {
        guard let reply = await ask(request) else { throw Reason.sessionEnded }
        _ = try GameLines.first(of: reply)
        return Array(reply.split(separator: "\n").dropFirst())
    }
}

/// The words of the engine's command lines, and what they stand for.
enum GameLines {
    static let interface = 1
    /// The engine's regions and the digit a cheat line names each by.
    static let regions = ["main": 0, "heap": 1]
    static let fixedRegion = "main"

    static func word(_ comparison: ValueComparison) -> String {
        switch comparison {
        case .equal: "eq"
        case .notEqual: "ne"
        case .greater: "gt"
        case .less: "lt"
        case .increased: "increased"
        case .decreased: "decreased"
        case .unchanged: "unchanged"
        case .changed: "changed"
        }
    }

    static func bytes(of kind: ValueKind) -> Int {
        switch kind {
        case .whole8: 1
        case .whole16: 2
        case .whole32, .decimal32: 4
        case .whole64, .decimal64: 8
        }
    }

    static func kind(of type: Substring) throws(Reason) -> ValueKind {
        switch type {
        case "u8", "i8": .whole8
        case "u16", "i16": .whole16
        case "u32", "i32": .whole32
        case "u64", "i64": .whole64
        case "f32": .decimal32
        case "f64": .decimal64
        default: throw Reason.needsNewerApp.with(["value-type": String(type)])
        }
    }

    /// A value the player typed, as the engine takes it.
    struct Typed {
        let kind: ValueKind
        let type: String
        let value: String
        /// How far a decimal value may be from the typed one and still count as it: half of the
        /// last digit typed, so 12.5 finds what the game shows as 12.5.
        let tolerance: String?
        let bits: UInt64

        init(_ text: String, as kind: ValueKind) throws(Reason) {
            let text = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            self.kind = kind
            guard !text.isEmpty else { throw Reason.valueInvalid }
            if kind.isDecimal {
                guard text.allSatisfy({ $0.isASCII && ($0.isNumber || "+-.eE".contains($0)) }), let number = Double(text), number.isFinite else { throw Reason.valueInvalid }
                let decimals = text.contains(where: { "eE".contains($0) }) ? nil : text.firstIndex(of: ".").map { text.distance(from: $0, to: text.endIndex) - 1 } ?? 0
                type = kind == .decimal32 ? "f32" : "f64"
                value = "\(number)"
                tolerance = decimals.map { "\(0.5 * pow(10, -Double($0)))" }
                bits = kind == .decimal32 ? UInt64(Float(number).bitPattern) : number.bitPattern
                return
            }
            let width = 8 * GameLines.bytes(of: kind)
            tolerance = nil
            if let number = Int64(text), number < 0 {
                guard width == 64 || number >= -(Int64(1) << (width - 1)) else { throw Reason.valueInvalid }
                type = "i\(width)"
                value = String(number)
                bits = width == 64 ? UInt64(bitPattern: number) : UInt64(bitPattern: number) & ((UInt64(1) << width) - 1)
            } else if let number = UInt64(text) {
                guard width == 64 || number < UInt64(1) << width else { throw Reason.valueInvalid }
                let fitsSigned = number < UInt64(1) << (width - 1)
                type = (width >= 32 && fitsSigned ? "i" : "u") + String(width)
                value = String(number)
                bits = number
            } else {
                throw Reason.valueInvalid
            }
        }

        func operand(for comparison: ValueComparison) -> String {
            guard let tolerance, comparison == .equal || comparison == .notEqual else { return value }
            return "\(value) \(tolerance)"
        }
    }

    /// The request that puts the dump at `path` on the reader; the path is the rest of the line, so
    /// only a line break can't be in it.
    static func amiiboScan(_ path: String) -> String? {
        path.contains(where: \.isNewline) ? nil : "amiibo scan \(path)"
    }

    /// What the reader did with the dump; nil when the game doesn't take the request.
    static func amiiboScan(answer reply: String?) -> AmiiboScan? {
        switch reply?.prefix(while: { $0 != "\n" }) {
        case "ok": .placed
        case "err busy": .readerBusy
        case "err not-amiibo": .notADump
        default: nil
        }
    }

    static func first(of reply: String) throws(Reason) -> [Substring] {
        let words = reply.prefix { $0 != "\n" }.split(separator: " ")
        guard let verdict = words.first else { throw Reason.unexpected.with(["answer": "empty"]) }
        if verdict == "ok" { return Array(words.dropFirst()) }
        switch words.dropFirst().first {
        case "no-game": throw Reason.sessionEnded
        case "value": throw Reason.valueInvalid
        case "too-many": throw Reason.tooManyPlaces
        case "place": throw Reason.placeGone
        case "full": throw Reason.busy
        case "no-search": throw Reason.notFound
        case "memory": throw Reason.notEnoughSpace
        case let why: throw Reason.unexpected.with(["answer": String(why ?? "")])
        }
    }

    static func state(_ words: [Substring], kind: ValueKind) throws(Reason) -> ValueSearchState {
        guard words.count >= 3, let found = Int(words[1]), let kept = Int(words[2]) else { throw Reason.unexpected.with(["answer": "state"]) }
        return ValueSearchState(kind: kind, found: found, kept: kept)
    }

    static func result(_ words: [Substring], kind: ValueKind) throws(Reason) -> ValueSearchState {
        guard words.count >= 2, let found = Int(words[0]), let kept = Int(words[1]) else { throw Reason.unexpected.with(["answer": "search"]) }
        return ValueSearchState(kind: kind, found: found, kept: kept)
    }

    static func place(_ line: Substring, kind: ValueKind) throws(Reason) -> FoundPlace {
        let words = line.split(separator: " ")
        guard words.count == 4, regions[String(words[0])] != nil else { throw Reason.unexpected.with(["answer": "place"]) }
        return FoundPlace(id: "\(words[0])+\(words[1])", isFixed: words[0] == fixedRegion, matched: shown(words[2], kind: kind), current: words[3] == "?" ? nil : shown(words[3], kind: kind))
    }

    static func held(_ line: Substring) throws(Reason) -> HeldPlace {
        let words = line.split(separator: " ")
        guard words.count == 4 else { throw Reason.unexpected.with(["answer": "hold"]) }
        let kind = try kind(of: words[0])
        return HeldPlace(id: "\(words[1])+\(words[2])", kind: kind, value: shown(words[3], kind: kind))
    }

    /// The engine prints a decimal value with every digit it stores; the player reads the
    /// shortest number that is the same value.
    static func shown(_ value: Substring, kind: ValueKind) -> String {
        switch kind {
        case .decimal32: Float(value).map { "\($0)" } ?? String(value)
        case .decimal64: Double(value).map { "\($0)" } ?? String(value)
        default: String(value)
        }
    }

    static func parts(of place: FoundPlace.ID) throws(Reason) -> (region: String, offset: UInt64) {
        let parts = place.split(separator: "+")
        guard parts.count == 2, regions[String(parts[0])] != nil, let offset = UInt64(parts[1], radix: 16) else { throw Reason.placeGone }
        return (String(parts[0]), offset)
    }

    static func address(_ place: FoundPlace.ID) throws(Reason) -> String {
        let (region, offset) = try parts(of: place)
        return "\(region) \(String(offset, radix: 16))"
    }

    /// A cheat that stores the value at the place on every pass: the cheat format's first
    /// instruction, which names the value's size, the region and a 40-bit offset.
    static func cheatCode(_ typed: Typed, at place: FoundPlace.ID) throws(Reason) -> String {
        let (region, offset) = try parts(of: place)
        guard let digit = regions[region], offset < UInt64(1) << 40 else { throw Reason.placeGone }
        let size = bytes(of: typed.kind)
        let head = "0\(size)\(digit)000" + hex(offset >> 32, digits: 2) + " " + hex(offset & 0xFFFF_FFFF, digits: 8)
        let value = size == 8 ? hex(typed.bits >> 32, digits: 8) + " " + hex(typed.bits & 0xFFFF_FFFF, digits: 8) : hex(typed.bits, digits: 8)
        return head + " " + value
    }

    private static func hex(_ number: UInt64, digits: Int) -> String {
        let text = String(number, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, digits - text.count)) + text
    }
}
