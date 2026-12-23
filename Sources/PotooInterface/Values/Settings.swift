import Foundation

/// A setting's value.
public enum SettingValue: Codable, Hashable, Sendable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    /// Structured values of custom kinds (button maps, touch layouts), in the kind's own format.
    case data(Data)

    private enum CodingKeys: String, CodingKey {
        case bool, int, double, string, data
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let key = container.allKeys.first, container.allKeys.count == 1 else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "one value expected"))
        }
        switch key {
        case .bool: self = .bool(try container.decode(Bool.self, forKey: key))
        case .int: self = .int(try container.decode(Int.self, forKey: key))
        case .double: self = .double(try container.decode(Double.self, forKey: key))
        case .string: self = .string(try container.decode(String.self, forKey: key))
        case .data: self = .data(try container.decode(Data.self, forKey: key))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .bool(let value): try container.encode(value, forKey: .bool)
        case .int(let value): try container.encode(value, forKey: .int)
        case .double(let value): try container.encode(value, forKey: .double)
        case .string(let value): try container.encode(value, forKey: .string)
        case .data(let value): try container.encode(value, forKey: .data)
        }
    }
}

/// Text in several languages, keyed by BCP 47 tag: what a mod's author wrote. The app's own
/// settings and an engine's are plain English, which the app shows through its `RegisteredText`
/// catalog.
public struct LocalizedText: Codable, Hashable, Sendable, ExpressibleByStringLiteral {
    public var values: [String: String]

    public init(_ values: [String: String]) {
        self.values = values
    }

    public init(stringLiteral value: String) {
        self.values = ["en": value]
    }

    /// The text for the first preferred language that has one, else English, else any.
    public func resolved(for preferredLanguages: [String]) -> String {
        for language in preferredLanguages {
            var tag = Substring(language)
            while true {
                if let text = values[String(tag)] { return text }
                guard let end = tag.lastIndex(of: "-") else { break }
                tag = tag[..<end]
            }
        }
        return values["en"] ?? values.values.sorted().first ?? ""
    }
}

/// One option of a choice setting.
public struct SettingOption: Codable, Hashable, Sendable {
    public var value: SettingValue
    public var title: LocalizedText

    public init(value: SettingValue, title: LocalizedText) {
        self.value = value
        self.title = title
    }
}

/// How a setting is edited. The settings screen draws every built-in kind; a custom kind is
/// drawn by the editor registered under its name, and shown read-only with a reason if none is.
public enum SettingKind: Codable, Hashable, Sendable {
    case toggle
    case choice([SettingOption])
    case range(lower: Double, upper: Double, step: Double)
    case text
    case folder
    case custom(String)
}

/// Where a setting's value may be set and changed.
public enum SettingScope: String, Codable, Hashable, Sendable {
    case global
    /// Global, and a game may change it.
    case globalOrGame
    case game
    /// The app's own, not a game's: the page it belongs to draws it, never a page of game
    /// settings.
    case app
}

/// The layers a value can come from; a later layer wins.
public enum SettingLayer: Int, Codable, CodingKeyRepresentable, CaseIterable, Comparable, Sendable {
    /// The default given at registration, per device class.
    case registered = 1
    /// The game's recommended value, shipped with its build.
    case recommended
    /// The person's choice, synced to their devices.
    case person
    /// The choice for this class of device, synced.
    case deviceClass
    /// This device only.
    case device
    /// This session only, never saved; rooms put their required values here.
    case session

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// When a changed value takes effect.
public enum SettingEffect: String, Codable, Hashable, Sendable {
    case immediately
    case nextSession
    case rebuild
}

/// Who turns the computed value into something that acts.
public enum SettingDelivery: String, Codable, Hashable, Sendable {
    /// The engine runtime, at launch.
    case engine
    /// The build manifest.
    case build
    /// The registering module reads it itself.
    case module
}

/// A setting appears only while another setting has one of these values.
public struct SettingCondition: Codable, Hashable, Sendable {
    public var setting: SettingID
    public var values: [SettingValue]

    public init(setting: SettingID, values: [SettingValue]) {
        self.setting = setting
        self.values = values
    }
}

/// One registered setting. Engines, build services, app modules and mods all register settings
/// this way; the settings screen draws them without code of its own.
public struct SettingDefinition: Codable, Hashable, Sendable, Registrable {
    public var id: SettingID
    public var kind: SettingKind
    public var title: LocalizedText
    public var summary: LocalizedText?
    public var group: String
    /// Shown on the global page and a game's page without opening "More".
    public var isCommon: Bool
    public var condition: SettingCondition?
    public var defaultValue: Varying<DeviceClass, SettingValue>
    public var scope: SettingScope
    public var layers: Set<SettingLayer>
    public var effect: SettingEffect
    public var delivery: SettingDelivery

    public init(id: SettingID, kind: SettingKind, title: LocalizedText, summary: LocalizedText? = nil, group: String, isCommon: Bool = false, condition: SettingCondition? = nil, defaultValue: Varying<DeviceClass, SettingValue>, scope: SettingScope = .globalOrGame, layers: Set<SettingLayer> = Set(SettingLayer.allCases), effect: SettingEffect = .nextSession, delivery: SettingDelivery) {
        self.id = id
        self.kind = kind
        self.title = title
        self.summary = summary
        self.group = group
        self.isCommon = isCommon
        self.condition = condition
        self.defaultValue = defaultValue
        self.scope = scope
        self.layers = layers.union([.registered])
        self.effect = effect
        self.delivery = delivery
    }

    public var key: SettingID { id }

    /// Whether the current registration accepts `value`: the right type, one of the options,
    /// inside the range. Custom kinds accept what their editor wrote.
    public func accepts(_ value: SettingValue) -> Bool {
        switch (kind, value) {
        case (.toggle, .bool), (.text, .string), (.folder, .string), (.custom, _): true
        case (.choice(let options), _): options.contains { $0.value == value }
        case (.range(let lower, let upper, _), .int(let number)): (lower...upper).contains(Double(number))
        case (.range(let lower, let upper, _), .double(let number)): (lower...upper).contains(number)
        default: false
        }
    }

    /// The value in effect: the latest allowed layer with a value the registration still accepts,
    /// else the registered default. Values from layers no longer allowed, or no longer valid
    /// (an option a game update removed), are ignored, not deleted.
    public func resolve(_ values: [SettingLayer: SettingValue], on deviceClass: DeviceClass) -> ResolvedSetting {
        for layer in SettingLayer.allCases.reversed() where layer != .registered && layers.contains(layer) {
            if let value = values[layer], accepts(value) { return ResolvedSetting(value: value, layer: layer) }
        }
        return ResolvedSetting(value: defaultValue[deviceClass], layer: .registered)
    }
}

/// A computed value and the layer it came from, so the interface can show and undo its source.
public struct ResolvedSetting: Hashable, Sendable {
    public var value: SettingValue
    public var layer: SettingLayer

    public init(value: SettingValue, layer: SettingLayer) {
        self.value = value
        self.layer = layer
    }
}
