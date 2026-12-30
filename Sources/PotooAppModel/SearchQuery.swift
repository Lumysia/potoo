import Foundation

public struct SearchQuery: Hashable, Sendable {
    private let text: String

    public init(_ typed: String) {
        text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isEmpty: Bool { text.isEmpty }

    public func matches(_ texts: String?...) -> Bool {
        isEmpty || texts.contains { $0?.localizedStandardContains(text) == true }
    }
}
