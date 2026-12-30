import Foundation

public struct SearchQuery: Hashable, Sendable {
    private static let lead = 30

    let text: String

    public init(_ typed: String) {
        text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isEmpty: Bool { text.isEmpty }

    public func matches(_ texts: String?...) -> Bool {
        isEmpty || texts.contains { $0?.localizedStandardContains(text) == true }
    }

    /// The text from shortly before the first match, on one line, so the match shows in a short row.
    public func excerpt(of body: String) -> String {
        let line = body.split(whereSeparator: \.isNewline).joined(separator: " ")
        guard let match = line.localizedStandardRange(of: text), line.distance(from: line.startIndex, to: match.lowerBound) > Self.lead else { return line }
        let start = line.index(match.lowerBound, offsetBy: -Self.lead)
        let word = line[start..<match.lowerBound].firstIndex(of: " ").map(line.index(after:)) ?? start
        return "…" + line[word...]
    }
}
