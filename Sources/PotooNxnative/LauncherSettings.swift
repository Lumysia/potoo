import Foundation
import PotooInterface

struct LauncherSettings: Sendable {
    struct Row: Decodable, Sendable {
        var env: String
        var kind: String
        var section: String?
        var label: String
        var note: String?
        var `default`: String
        var options: [[String]]?
        var min: Double?
        var max: Double?
        var step: Double?
        var on: String?
        var off: String?
        var level: String?
        var needs: String?
    }

    private struct List: Decodable {
        var schema: Int?
        var settings: [Row]
    }

    static let prefix = "engine.nxnative."
    static let potooDefaults: [String: Varying<DeviceClass, String?>] = [
        "DM_PSO_PREBUILD": Varying("0"),
        "DM_OPMODE": Varying(nil, exceptions: [.iPhone: "0"]),
    ]

    let rows: [Row]

    init(rows: [Row]) {
        self.rows = rows
    }

    init(contentsOf file: URL) throws(Reason) {
        guard let data = try? Data(contentsOf: file) else {
            self.init(rows: [])
            return
        }
        let list: List
        do {
            list = try JSONDecoder().decode(List.self, from: data)
        } catch {
            throw Reason.malformed.with(["file": "launcher.json"])
        }
        guard (list.schema ?? 1) == 1 else { throw Reason.needsNewerApp.with(["file": "launcher.json"]) }
        self.init(rows: list.settings.filter { !LaunchEnvironment.owned.contains($0.env) })
    }

    static func id(of env: String) -> SettingID {
        SettingID(prefix + env)
    }

    var definitions: [SettingDefinition] {
        rows.compactMap { row in
            guard let kind = kind(of: row), let defaultValue = defaultValue(of: row) else { return nil }
            return SettingDefinition(id: Self.id(of: row.env), kind: kind, title: LocalizedText(["en": row.label]), summary: row.note.map { LocalizedText(["en": $0]) }, group: row.section ?? "Game", isCommon: row.level == "basic", condition: condition(of: row), defaultValue: defaultValue, scope: .globalOrGame, effect: .nextSession, delivery: .engine)
        }
    }

    func environment(_ settings: [SettingID: SettingValue]) -> [String: String] {
        var environment: [String: String] = [:]
        for row in rows {
            guard let value = settings[Self.id(of: row.env)], let text = text(value, of: row) else { continue }
            environment[row.env] = text
        }
        return environment
    }

    func env(of setting: SettingID) -> String? {
        guard setting.rawValue.hasPrefix(Self.prefix) else { return nil }
        let env = String(setting.rawValue.dropFirst(Self.prefix.count))
        return rows.contains { $0.env == env } ? env : nil
    }

    func setting(_ env: String, text: String) -> (setting: SettingID, value: SettingValue)? {
        guard let row = rows.first(where: { $0.env == env }), let value = value(text, of: row),
              let definition = definitions.first(where: { $0.id == Self.id(of: env) }), definition.accepts(value)
        else { return nil }
        return (definition.id, value)
    }

    func text(_ value: SettingValue, of env: String) -> String? {
        rows.first { $0.env == env }.flatMap { text(value, of: $0) }
    }

    private func defaultValue(of row: Row) -> Varying<DeviceClass, SettingValue>? {
        let chosen = Self.potooDefaults[row.env]
        guard let base = value((chosen?.base).flatMap { $0 } ?? row.default, of: row) else { return nil }
        let exceptions = (chosen?.exceptions ?? [:]).compactMapValues { $0.flatMap { value($0, of: row) } }
        return Varying(base, exceptions: exceptions)
    }

    private func kind(of row: Row) -> SettingKind? {
        switch row.kind {
        case "choice":
            let options = (row.options ?? []).compactMap { pair -> SettingOption? in
                guard let value = pair.first else { return nil }
                return SettingOption(value: .string(value), title: LocalizedText(["en": pair.count > 1 ? pair[1] : value]))
            }
            return .choice(options)
        case "range":
            guard let lower = row.min, let upper = row.max else { return nil }
            return .range(lower: lower, upper: upper, step: row.step ?? 0)
        case "toggle":
            return row.on != nil && row.off != nil ? .toggle : nil
        default:
            return nil
        }
    }

    private func value(_ text: String, of row: Row) -> SettingValue? {
        switch row.kind {
        case "choice": .string(text)
        case "range": Double(text).map(SettingValue.double)
        case "toggle": text == row.on ? .bool(true) : text == row.off ? .bool(false) : nil
        default: nil
        }
    }

    private func text(_ value: SettingValue, of row: Row) -> String? {
        switch (row.kind, value) {
        case ("choice", .string(let text)): text
        case ("range", .double(let number)): String(number)
        case ("range", .int(let number)): String(number)
        case ("toggle", .bool(let on)): on ? row.on : row.off
        default: nil
        }
    }

    private func condition(of row: Row) -> SettingCondition? {
        guard let needs = row.needs, let equals = needs.firstIndex(of: "=") else { return nil }
        let env = String(needs[..<equals])
        let wanted = String(needs[needs.index(after: equals)...])
        guard let parent = rows.first(where: { $0.env == env }), let value = value(wanted, of: parent) else { return nil }
        return SettingCondition(setting: Self.id(of: env), values: [value])
    }
}
