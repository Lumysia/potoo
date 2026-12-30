import Foundation
import PotooInterface

/// What a player may change about PSP games. The engine follows the file they are written to while a game runs.
enum PSPSettings {
    private static let prefix = "engine.ppsspp."
    private static let confirm = "confirm"

    static let all: [SettingDefinition] = [
        SettingDefinition(
            id: id("scale"), kind: .choice([SettingOption(value: .int(0), title: "Automatic")] + (1...8).map { SettingOption(value: .int($0), title: LocalizedText(["en": "\($0)×"])) }),
            title: "Render scale", summary: "How many times the console’s own 480 × 272 a game is drawn at. Automatic fits the screen.", group: "Performance", isCommon: true,
            defaultValue: Varying(.int(0)), effect: .immediately, delivery: .engine
        ),
        SettingDefinition(
            id: id("frameSkip"), kind: .choice([
                SettingOption(value: .int(0), title: "Off"),
                SettingOption(value: .int(-1), title: "When the game falls behind"),
                SettingOption(value: .int(1), title: "Every other frame"),
                SettingOption(value: .int(2), title: "Two of three frames"),
            ]),
            title: "Skip frames", summary: "The game keeps its speed and shows fewer pictures. Helps where a game runs too slowly.", group: "Performance",
            defaultValue: Varying(.int(0)), effect: .immediately, delivery: .engine
        ),
        SettingDefinition(
            id: id("filtering"), kind: .choice([
                SettingOption(value: .string("auto"), title: "Game default"),
                SettingOption(value: .string("linear"), title: "Smooth"),
                SettingOption(value: .string("nearest"), title: "Sharp pixels"),
                SettingOption(value: .string("best"), title: "Best quality"),
            ]),
            title: "Texture filtering", group: "Performance",
            defaultValue: Varying(.string("auto")), effect: .immediately, delivery: .engine
        ),
        SettingDefinition(
            id: id("speed"), kind: .choice([50, 75, 100, 150, 200, 300].map { SettingOption(value: .int($0), title: LocalizedText(["en": "\($0)%"])) }),
            title: "Game speed", summary: "In a room every game runs at 100%.", group: "Game", isCommon: true,
            defaultValue: Varying(.int(100)), effect: .immediately, delivery: .engine
        ),
        SettingDefinition(
            id: id(confirm), kind: .choice([
                SettingOption(value: .string("cross"), title: "Cross"),
                SettingOption(value: .string("circle"), title: "Circle"),
            ]),
            title: "Button that confirms", summary: "What the console tells games to use. Some games keep to their own.", group: "Controls",
            defaultValue: Varying(.string("cross")), delivery: .engine
        ),
    ]

    static let live = Set(all.filter { $0.effect == .immediately }.map(\.id))

    static func write(_ settings: [SettingID: SettingValue], to file: URL) throws(Reason) {
        var values: [String: Any] = [:]
        for definition in all {
            guard let value = settings[definition.id], definition.accepts(value) else { continue }
            values[String(definition.id.rawValue.dropFirst(prefix.count))] = value.plain
        }
        try write(values, to: file)
    }

    static func change(_ setting: SettingID, to value: SettingValue, in file: URL) throws(Reason) {
        guard live.contains(setting), let definition = all.first(where: { $0.id == setting }) else { throw Reason.unsupported.with(["setting": setting.rawValue]) }
        guard definition.accepts(value) else { throw Reason.malformed.with(["setting": setting.rawValue]) }
        var values = (try? JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]) ?? [:]
        values[String(setting.rawValue.dropFirst(prefix.count))] = value.plain
        try write(values, to: file)
    }

    private static func id(_ name: String) -> SettingID { SettingID(prefix + name) }

    private static func write(_ values: [String: Any], to file: URL) throws(Reason) {
        do {
            try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys]).write(to: file, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }
}

extension SettingValue {
    fileprivate var plain: Any {
        switch self {
        case .bool(let value): value
        case .int(let value): value
        case .double(let value): value
        case .string(let value): value
        case .data(let value): value.base64EncodedString()
        }
    }
}
