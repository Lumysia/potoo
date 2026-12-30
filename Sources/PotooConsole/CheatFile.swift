import Foundation
import PotooInterface

struct CheatFile {
    static let codeExample = "04000000 00123456 0000270F"

    struct Entry: Equatable {
        var name: String
        var isAlways = false
        var lines: [String] = []

        var hasCode: Bool {
            lines.contains { CheatFile.words(in: $0) == .code }
        }

        var code: String {
            lines.joined(separator: "\n")
        }

        var marker: Marker? {
            guard name.hasSuffix("--") else { return nil }
            if name.hasPrefix(Marker.startsWith) { return .start(String(name.dropFirst(Marker.startsWith.count).dropLast(2))) }
            return name.hasPrefix(Marker.endsWith) ? .end : nil
        }

        var text: String {
            ([isAlways ? "{\(name)}" : "[\(name)]"] + lines).joined(separator: "\n") + "\n"
        }

        var sameness: String {
            guard hasCode else { return "label " + name }
            let words = lines.map { $0.split { $0 == " " || $0 == "\t" }.joined(separator: " ").uppercased() }
            return (isAlways ? "always\n" : "choice\n") + words.joined(separator: "\n")
        }
    }

    enum Marker: Equatable {
        case start(String), end

        static let startsWith = "--SectionStart:"
        static let endsWith = "--SectionEnd:"
    }

    struct Choice: Equatable {
        var key: String
        var entry: Entry
        var section: String?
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

    var choices: [Choice] {
        var seen: [String: Int] = [:]
        var choices: [Choice] = []
        var section: String?
        for entry in entries {
            switch entry.marker {
            case .start(let name): section = name
            case .end: section = nil
            case nil: break
            }
            let earlier = seen[entry.name, default: 0]
            seen[entry.name] = earlier + 1
            guard !entry.isAlways, entry.hasCode else { continue }
            choices.append(Choice(key: earlier == 0 ? entry.name : "\(entry.name) #\(earlier + 1)", entry: entry, section: section))
        }
        return choices
    }

    var text: String {
        entries.map(\.text).joined(separator: "\n")
    }

    static func merged(_ files: [CheatFile]) -> CheatFile {
        var seen: Set<String> = []
        var merged = CheatFile("")
        merged.entries = files.flatMap(\.entries).filter { seen.insert($0.sameness).inserted }
        return merged
    }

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

    static func words(in line: String) -> Words {
        let tokens = line.split { $0 == " " || $0 == "\t" }
        if tokens.isEmpty { return .none }
        return tokens.allSatisfy { $0.utf8.count.isMultiple(of: 8) && $0.allSatisfy(\.isHexDigit) } ? .code : .other
    }

    static func entry(name: String, code: String) throws(Reason) -> Entry {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name.utf8.count <= longestName, !name.contains(where: { "[]{}".contains($0) || $0.isNewline }) else { throw .cheatNameInvalid }
        var lines: [String] = []
        for (number, line) in code.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            switch words(in: String(line)) {
            case .none: continue
            case .code: lines.append(line.split { $0 == " " || $0 == "\t" }.joined(separator: " ").uppercased())
            case .other: throw Reason.cheatCodeInvalid.with(["line": String(number + 1), "example": codeExample])
            }
        }
        guard !lines.isEmpty else { throw Reason.cheatCodeInvalid.with(["line": "0"]) }
        return Entry(name: name, lines: lines)
    }

    private static func cut(_ name: Substring) -> String {
        var bytes = Array(name.utf8)
        guard bytes.count > longestName else { return String(name) }
        var keep = longestName
        while keep > 0, bytes[keep] & 0xC0 == 0x80 { keep -= 1 }
        bytes.removeSubrange(keep...)
        return String(decoding: bytes, as: UTF8.self)
    }
}
