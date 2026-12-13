import Foundation

struct EnvCatalogue: Sendable {
    enum Class: String, Sendable {
        case player, `switch`, path, diagnostic, test
    }

    private(set) var classes: [String: Class] = [:]

    var isEmpty: Bool { classes.isEmpty }

    static func read(_ files: [URL]) -> EnvCatalogue {
        var catalogue = EnvCatalogue()
        for file in files {
            guard let text = Files.text(file) else { continue }
            for line in text.split(separator: "\n").dropFirst() {
                let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
                guard fields.count >= 2, let kind = Class(rawValue: String(fields[1])) else { continue }
                catalogue.classes[String(fields[0])] = kind
            }
        }
        return catalogue
    }

    func classOf(_ env: String) -> Class? { classes[env] }
}

struct LauncherList: Sendable {
    struct Row: Sendable {
        var env: String
        var kind: String
        var section: String
        var label: String
        var defaultValue: String
        var options: [String]
        var min: Double?
        var max: Double?
        var on: String?
        var off: String?
        var level: String?
        var needs: String?
    }

    var rows: [String: Row]

    static func read(_ url: URL) -> LauncherList? {
        guard let data = Files.data(url), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let settings = object["settings"] as? [[String: Any]] else { return nil }
        var rows: [String: Row] = [:]
        for setting in settings {
            guard let env = setting["env"] as? String, let kind = setting["kind"] as? String else { continue }
            let options = (setting["options"] as? [[String]] ?? []).compactMap(\.first)
            rows[env] = Row(
                env: env, kind: kind, section: setting["section"] as? String ?? "", label: setting["label"] as? String ?? env,
                defaultValue: setting["default"] as? String ?? "", options: options,
                min: (setting["min"] as? NSNumber)?.doubleValue, max: (setting["max"] as? NSNumber)?.doubleValue,
                on: setting["on"] as? String, off: setting["off"] as? String, level: setting["level"] as? String, needs: setting["needs"] as? String
            )
        }
        return LauncherList(rows: rows)
    }

    func row(_ env: String) -> Row? { rows[env] }
}

extension LauncherList.Row {
    func allows(_ value: String) -> Bool {
        switch kind {
        case "choice": return options.contains(value)
        case "toggle": return value == on || value == off
        case "range":
            guard let number = Double(value), let min, let max else { return false }
            return number >= min - 1e-9 && number <= max + 1e-9
        default: return false
        }
    }

    func isDefault(_ value: String) -> Bool {
        if value == defaultValue { return true }
        guard let left = Double(value), let right = Double(defaultValue) else { return false }
        return abs(left - right) < 1e-9
    }

    var parent: (env: String, value: String)? {
        guard let needs, let separator = needs.firstIndex(of: "=") else { return nil }
        return (String(needs[needs.startIndex..<separator]), String(needs[needs.index(after: separator)...]))
    }
}
