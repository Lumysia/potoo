import Foundation
import PotooInterface

/// A cheat file as the engine reads it: `[Name]` and `{Name}` headers, each followed by lines of
/// eight-digit hex words. Read here as far as choosing and editing cheats needs: the entries in
/// order, which of them a player can turn on, and the name each goes by in the build's file of
/// choices.
struct CheatFile {
    struct Entry: Equatable {
        var name: String
        /// A `{Name}` entry: always on, never a choice.
        var isAlways = false
        /// The lines under the header that hold anything, without the space around them.
        var lines: [String] = []

        /// An entry without code is a label (credits, a section mark), never a cheat.
        var hasCode: Bool {
            lines.contains { CheatFile.words(in: $0) == .code }
        }

        var code: String {
            lines.joined(separator: "\n")
        }

        var text: String {
            ([isAlways ? "{\(name)}" : "[\(name)]"] + lines).joined(separator: "\n") + "\n"
        }

        /// What makes two entries the same cheat: the same code, however each names it and
        /// spaces its words; a label is the same as another of its name.
        var sameness: String {
            guard hasCode else { return "label " + name }
            let words = lines.map { $0.split { $0 == " " || $0 == "\t" }.joined(separator: " ").uppercased() }
            return (isAlways ? "always\n" : "choice\n") + words.joined(separator: "\n")
        }
    }

    struct Choice: Equatable {
        /// The entry's line in the choices file: its name, or `Name #2` for a second entry of that name.
        var key: String
        var entry: Entry
    }

    enum Words { case none, code, other }

    static let longestName = 127

    var entries: [Entry]

    init(_ text: String) {
        var entries: [Entry] = []
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            var rest = Substring(line.drop { $0 == " " || $0 == "\t" })
            if let open = rest.first, open == "[" || open == "{" {
                let close: Character = open == "[" ? "]" : "}"
                guard let end = rest.firstIndex(of: close), end > rest.index(after: rest.startIndex) else { continue }
                entries.append(Entry(name: Self.cut(rest[rest.index(after: rest.startIndex)..<end]), isAlways: open == "{"))
                rest = rest[rest.index(after: end)...]
            }
            guard !entries.isEmpty, !rest.allSatisfy(\.isWhitespace) else { continue }
            entries[entries.count - 1].lines.append(rest.trimmingCharacters(in: .whitespaces))
        }
        self.entries = entries
    }

    /// Entries the player can turn on and off, in the file's order, each under its key.
    var choices: [Choice] {
        var seen: [String: Int] = [:]
        var choices: [Choice] = []
        for entry in entries {
            let earlier = seen[entry.name, default: 0]
            seen[entry.name] = earlier + 1
            guard !entry.isAlways, entry.hasCode else { continue }
            choices.append(Choice(key: earlier == 0 ? entry.name : "\(entry.name) #\(earlier + 1)", entry: entry))
        }
        return choices
    }

    var text: String {
        entries.map(\.text).joined(separator: "\n")
    }

    /// Several collections' files for one build as one: each file's entries in turn, leaving out
    /// any entry that is the same cheat as one already taken.
    static func merged(_ files: [CheatFile]) -> CheatFile {
        var seen: Set<String> = []
        var merged = CheatFile("")
        merged.entries = files.flatMap(\.entries).filter { seen.insert($0.sameness).inserted }
        return merged
    }

    /// The file the engine reads for a build: the collection's entries with the player's own in
    /// place of the ones they stand for (the first of the same name), and the rest of the
    /// player's own after them.
    static func joined(collection: CheatFile, own: CheatFile) -> CheatFile {
        var left = own.entries
        var entries = collection.entries.map { entry -> Entry in
            guard !entry.isAlways, let index = left.firstIndex(where: { $0.name == entry.name }) else { return entry }
            return left.remove(at: index)
        }
        entries += left
        var joined = CheatFile("")
        joined.entries = entries
        return joined
    }

    /// Whether a line holds whole code words, the way the engine cuts them: tokens of hex digits
    /// whose lengths are multiples of eight.
    static func words(in line: String) -> Words {
        let tokens = line.split { $0 == " " || $0 == "\t" }
        if tokens.isEmpty { return .none }
        return tokens.allSatisfy { $0.utf8.count.isMultiple(of: 8) && $0.allSatisfy(\.isHexDigit) } ? .code : .other
    }

    /// An entry from what a player typed, or why the engine wouldn't take it: `cheatNameInvalid`,
    /// `cheatCodeInvalid` with the line that isn't code.
    static func entry(name: String, code: String) throws(Reason) -> Entry {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name.utf8.count <= longestName, !name.contains(where: { "[]{}".contains($0) || $0.isNewline }) else { throw .cheatNameInvalid }
        var lines: [String] = []
        for (number, line) in code.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            switch words(in: String(line)) {
            case .none: continue
            case .code: lines.append(line.split { $0 == " " || $0 == "\t" }.joined(separator: " ").uppercased())
            case .other: throw Reason.cheatCodeInvalid.with(["line": String(number + 1)])
            }
        }
        guard !lines.isEmpty else { throw Reason.cheatCodeInvalid.with(["line": "0"]) }
        return Entry(name: name, lines: lines)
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
