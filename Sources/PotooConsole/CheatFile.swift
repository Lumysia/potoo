import Foundation

/// A cheat file as the engine reads it: `[Name]` and `{Name}` headers, each followed by lines of
/// eight-digit hex words. Only what choosing cheats needs is read here: which entries a player
/// can turn on, and the name each goes by in the build's file of choices.
struct CheatFile {
    struct Entry: Equatable {
        /// The entry's line in the choices file: its name, or `Name #2` for a second entry of that name.
        var key: String
        var name: String
    }

    static let longestName = 127

    /// Entries the player can turn on and off, in the file's order. Entries that are always on
    /// (`{Name}`) and ones without code (credits, section marks) are not among them.
    let choices: [Entry]

    init(_ text: String) {
        var entries: [(name: String, always: Bool, hasCode: Bool)] = []
        for line in text.split(whereSeparator: \.isNewline) {
            var rest = Substring(line.drop { $0 == " " || $0 == "\t" })
            if let open = rest.first, open == "[" || open == "{" {
                let close: Character = open == "[" ? "]" : "}"
                guard let end = rest.firstIndex(of: close), end > rest.index(after: rest.startIndex) else { continue }
                entries.append((Self.cut(rest[rest.index(after: rest.startIndex)..<end]), open == "{", false))
                rest = rest[rest.index(after: end)...]
            }
            guard !entries.isEmpty else { continue }
            let words = rest.split { $0 == " " || $0 == "\t" }
            if !words.isEmpty, words.allSatisfy({ $0.utf8.count.isMultiple(of: 8) && $0.allSatisfy(\.isHexDigit) }) {
                entries[entries.count - 1].hasCode = true
            }
        }
        var seen: [String: Int] = [:]
        var choices: [Entry] = []
        for entry in entries {
            let earlier = seen[entry.name, default: 0]
            seen[entry.name] = earlier + 1
            guard !entry.always, entry.hasCode else { continue }
            choices.append(Entry(key: earlier == 0 ? entry.name : "\(entry.name) #\(earlier + 1)", name: entry.name))
        }
        self.choices = choices
    }

    /// A name as the engine keeps it: at most 127 bytes, cut on a character boundary.
    private static func cut(_ name: Substring) -> String {
        var bytes = Array(name.utf8)
        guard bytes.count > longestName else { return String(name) }
        var keep = longestName
        while keep > 0, bytes[keep] & 0xC0 == 0x80 { keep -= 1 }
        bytes.removeSubrange(keep...)
        return String(decoding: bytes, as: UTF8.self)
    }
}
