import Foundation
import PotooInterface

/// The file the PSP's cheat tools share: `_S` the disc, `_G` the game, then each cheat as a `_C0` or
/// `_C1` line with its name, off or on, and its instructions as `_L` or `_M` lines.
struct PSPCheatFile: Equatable {
    static let example = "_L 0x20123456 0x0000270F"

    struct Entry: Equatable {
        var name: String
        var isOn = false
        var lines: [String] = []
    }

    /// What comes before the first cheat, besides the disc.
    private var head: [String] = []
    var entries: [Entry] = []

    init(_ text: String) {
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty && !line.hasPrefix("_S") {
            if let entry = Self.header(line) {
                entries.append(entry)
            } else if entries.isEmpty {
                head.append(line)
            } else {
                entries[entries.count - 1].lines.append(line)
            }
        }
    }

    /// An unreadable file is a problem to tell of: writing in place of it would lose what it holds.
    init(contentsOf file: URL) throws(Reason) {
        guard FileManager.default.fileExists(atPath: file.path) else {
            self.init("")
            return
        }
        do {
            self.init(String(decoding: try Data(contentsOf: file), as: UTF8.self))
        } catch {
            throw Reason.cheatsUnreadable.with(["cause": Reason(error).code])
        }
    }

    func text(for disc: String) -> String {
        let cheats = entries.flatMap { ["_C\($0.isOn ? 1 : 0) \($0.name)"] + $0.lines }
        return (["_S \(disc.prefix(4))-\(disc.dropFirst(4))"] + head + cheats).map { $0 + "\n" }.joined()
    }

    /// Every cheat with an id of its own: its name, and for a later one of the same name its number too.
    var choices: [(id: Cheat.ID, entry: Entry)] {
        var seen: [String: Int] = [:]
        return entries.map { entry in
            let number = (seen[entry.name] ?? 0) + 1
            seen[entry.name] = number
            return (number == 1 ? entry.name : "\(entry.name)#\(number)", entry)
        }
    }

    func index(of cheat: Cheat.ID) -> Int? { choices.firstIndex { $0.id == cheat } }

    /// What a player typed or pasted. A piece of a cheat file may bring several cheats with their names.
    static func entries(name: String, code: String) throws(Reason) -> [Entry] {
        let name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty else { throw Reason.cheatNameInvalid }
        var found = [Entry(name: name)]
        for (number, line) in code.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("_S") || line.hasPrefix("_G") { continue }
            if let entry = header(line) {
                found.append(Entry(name: entry.name))
            } else if let instruction = instruction(line) {
                found[found.count - 1].lines.append(instruction)
            } else {
                throw Reason.cheatCodeInvalid.with(["line": String(number + 1), "example": example])
            }
        }
        if found[0].lines.isEmpty { found.removeFirst() }
        found.removeAll(where: \.lines.isEmpty)
        guard !found.isEmpty else { throw Reason.cheatCodeInvalid.with(["line": "0"]) }
        if found.count == 1 { found[0].name = name }
        return found
    }

    private static func header(_ line: String) -> Entry? {
        guard line.hasPrefix("_C"), let state = line.dropFirst(2).first, ("0"..."9").contains(state) else { return nil }
        let name = line.dropFirst(3).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return Entry(name: name.isEmpty ? "?" : name, isOn: state != "0")
    }

    /// Two words of up to eight digits, with or without what a cheat file writes around them.
    private static func instruction(_ line: String) -> String? {
        var words = line.split(whereSeparator: \.isWhitespace).map(String.init), kind = "_L"
        if let first = words.first, ["_L", "_M"].contains(first) { kind = words.removeFirst() }
        let values = words.compactMap { word in
            let digits = word.lowercased().hasPrefix("0x") ? String(word.dropFirst(2)) : word
            return digits.count <= 8 && digits.allSatisfy(\.isHexDigit) ? UInt32(digits, radix: 16) : nil
        }
        guard words.count == 2, values.count == 2 else { return nil }
        return ([kind] + values.map { String(format: "0x%08X", $0) }).joined(separator: " ")
    }
}
