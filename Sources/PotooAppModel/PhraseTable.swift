import Foundation

/// The rows of a string table that translate text an engine or a build host writes. Such text can
/// carry a value ("extract 1.2.0"), so a row may hold `%@` in its place ("extract %@").
public struct PhraseTable: Sendable {
    public struct Match: Equatable, Sendable {
        public var phrase: String
        public var values: [String]

        public init(phrase: String, values: [String]) {
            self.phrase = phrase
            self.values = values
        }
    }

    private let fixed: Set<String>
    private let patterns: [(phrase: String, parts: [String])]

    public init(phrases: some Sequence<String>) {
        var fixed: Set<String> = []
        var patterns: [(phrase: String, parts: [String])] = []
        for phrase in phrases {
            let parts = phrase.components(separatedBy: "%@")
            if parts.count == 1 { fixed.insert(phrase) } else { patterns.append((phrase, parts)) }
        }
        self.fixed = fixed
        self.patterns = patterns.sorted { ($1.phrase.count, $0.phrase) < ($0.phrase.count, $1.phrase) }
    }

    /// The row for `text` and the values it carries; the most specific row wins.
    public func match(_ text: String) -> Match? {
        if fixed.contains(text) { return Match(phrase: text, values: []) }
        for pattern in patterns {
            if let values = Self.values(of: text, in: pattern.parts) { return Match(phrase: pattern.phrase, values: values) }
        }
        return nil
    }

    private static func values(of text: String, in parts: [String]) -> [String]? {
        guard text.hasPrefix(parts[0]) else { return nil }
        var rest = text.dropFirst(parts[0].count)
        var values: [String] = []
        for part in parts.dropFirst().dropLast() {
            guard let next = rest.range(of: part) else { return nil }
            values.append(String(rest[..<next.lowerBound]))
            rest = rest[next.upperBound...]
        }
        guard let last = parts.last, rest.hasSuffix(last) else { return nil }
        values.append(String(rest.dropLast(last.count)))
        return values.contains(where: \.isEmpty) ? nil : values
    }
}
