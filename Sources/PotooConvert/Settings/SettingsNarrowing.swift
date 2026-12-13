import Foundation

struct RawChoice: Sendable {
    var key: String
    var value: PlistValue
    var source: String
}

struct Narrowed: Sendable {
    var kept: [SettingChoicePlan] = []
    var dropped: [DroppedSetting] = []
    var unverified = 0
}

enum SettingsNarrowing {
    static func narrow(_ raw: [RawChoice], device: String, title: String?, list: LauncherList?, catalogue: EnvCatalogue) -> Narrowed {
        var result = Narrowed()
        let effective = Dictionary(raw.map { ($0.key, $0.value.text) }, uniquingKeysWith: { first, _ in first })
        func drop(_ choice: RawChoice, _ reason: DropReason) {
            result.dropped.append(DroppedSetting(key: choice.key, value: choice.value.text, device: device, title: title, reason: reason))
        }
        func keep(_ choice: RawChoice, row: LauncherList.Row? = nil, buildDefault: String?) {
            result.kept.append(SettingChoicePlan(key: choice.key, value: choice.value, buildDefault: buildDefault.map(PlistValue.string), device: device, source: choice.source, label: row?.label, section: row?.section))
        }
        for choice in raw {
            let text = choice.value.text
            if let row = list?.row(choice.key) {
                if row.isDefault(text) { drop(choice, .isOldDefault) } else if !row.allows(text) { drop(choice, .valueNotOffered) } else if let parent = row.parent, (effective[parent.env] ?? list?.row(parent.env)?.defaultValue) != parent.value { drop(choice, .parentSettingOff) } else { keep(choice, row: row, buildDefault: row.defaultValue) }
            } else if let own = OldAppKeys.launcherOnlyRows[choice.key] {
                if text == own.defaultValue { drop(choice, .isOldDefault) } else if !own.allowed.contains(text) { drop(choice, .valueNotOffered) } else { keep(choice, buildDefault: own.defaultValue) }
            } else {
                switch catalogue.classOf(choice.key) {
                case .player:
                    keep(choice, buildDefault: nil)
                    result.unverified += list == nil ? 1 : 0
                case .switch: drop(choice, .workaround)
                case .diagnostic: drop(choice, .diagnostic)
                case .test: drop(choice, .testOnly)
                case .path: drop(choice, .devicePath)
                case nil: drop(choice, .notInCatalogue)
                }
            }
        }
        return result
    }

    static func envLines(_ text: String?) -> [(key: String, value: String)] {
        var seen = Set<String>()
        var lines: [(key: String, value: String)] = []
        for line in (text ?? "").split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("#"), let equals = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[trimmed.startIndex..<equals]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            lines.append((key, String(trimmed[trimmed.index(after: equals)...]).trimmingCharacters(in: .whitespaces)))
        }
        return lines
    }
}
