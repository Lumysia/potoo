import Foundation

public enum MessageLinks {
    public static func link(in text: String) -> URL? {
        for word in text.split(whereSeparator: \.isWhitespace) {
            let trimmed = word.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?()[]{}<>\"'"))
            if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host()?.contains(".") == true {
                return url
            }
        }
        return nil
    }

    public static func isOnlyLink(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return link(in: trimmed).map { $0.absoluteString == trimmed } ?? false
    }
}
