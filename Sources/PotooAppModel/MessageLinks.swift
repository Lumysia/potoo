import Foundation

public enum MessageLinks {
    /// The first web link in a message's text, if it has one.
    public static func link(in text: String) -> URL? {
        for word in text.split(whereSeparator: \.isWhitespace) {
            let trimmed = word.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?()[]{}<>\"'"))
            if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host()?.contains(".") == true {
                return url
            }
        }
        return nil
    }

    /// Whether the text is nothing but the link, so a preview can stand in for it.
    public static func isOnlyLink(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return link(in: trimmed).map { $0.absoluteString == trimmed } ?? false
    }
}
