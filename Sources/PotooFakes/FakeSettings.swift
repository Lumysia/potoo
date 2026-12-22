import Foundation
import PotooInterface

/// The settings registry and layered values on one device. Person and device-class layers sync
/// through the fake world as `SettingChoice` records; the others stay here.
public actor FakeSettings: SettingsStore {
    private struct Scope: Hashable {
        var source: String
        var title: TitleID?
    }

    private let world: FakeWorld
    private let person: PersonID
    private let deviceClass: DeviceClass
    private var registered: [Scope: [SettingDefinition]] = [:]
    private var local: [SettingLayer: [String: SettingValue]] = [:]
    private let hub = EventHub<SettingID>()

    public init(world: FakeWorld, person: PersonID, deviceClass: DeviceClass) {
        self.world = world
        self.person = person
        self.deviceClass = deviceClass
    }

    public func register(_ definitions: [SettingDefinition], from source: String, for title: TitleID?) async {
        registered[Scope(source: source, title: title)] = definitions
        definitions.forEach { hub.send($0.id) }
    }

    public func register(_ definitions: [TitleID?: [SettingDefinition]], from source: String) async {
        let before = registered.filter { $0.key.source == source }.values.joined()
        registered = registered.filter { $0.key.source != source }
        for (title, definitions) in definitions where !definitions.isEmpty { registered[Scope(source: source, title: title)] = definitions }
        Set([Array(before), Array(definitions.values.joined())].joined().map(\.id)).forEach { hub.send($0) }
    }

    public func definitions(for title: TitleID?) async -> [SettingDefinition] {
        var seen: [SettingID: SettingDefinition] = [:]
        for (scope, definitions) in registered.sorted(by: { ($0.key.source, $0.key.title?.rawValue ?? "") < ($1.key.source, $1.key.title?.rawValue ?? "") }) where scope.title == title || scope.title == nil && registered[Scope(source: scope.source, title: title)] == nil {
            for definition in definitions where title != nil || definition.scope != .game {
                seen[definition.id] = definition
            }
        }
        return seen.values.sorted { ($0.group, $0.id) < ($1.group, $1.id) }
    }

    public func value(of setting: SettingID, for title: TitleID?) async -> ResolvedSetting? {
        guard let definition = await definitions(for: title).first(where: { $0.id == setting }) else { return nil }
        return definition.resolve(await layers(of: setting, for: title), on: deviceClass)
    }

    public func set(_ setting: SettingID, to value: SettingValue?, layer: SettingLayer, for title: TitleID?) async throws(Reason) {
        guard let definition = await definitions(for: title).first(where: { $0.id == setting }) else { throw .notFound }
        guard definition.layers.contains(layer), layer != .registered, layer != .session else { throw Reason.settingLayerNotAllowed.with(["layer": String(describing: layer)]) }
        if title != nil, definition.scope == .global || definition.scope == .app { throw .settingGlobalOnly }
        if let value, !definition.accepts(value) { throw .settingValueInvalid }
        switch layer {
        case .person:
            try await world.write(SettingChoice(setting: setting, title: title, layer: .person, value: value), for: person)
        case .deviceClass:
            try await world.write(SettingChoice(setting: setting, title: title, layer: .deviceClass(deviceClass), value: value), for: person)
        default:
            local[layer, default: [:]][Self.key(setting, title)] = value
        }
        hub.send(setting)
    }

    public func resolve(for title: TitleID, delivery: SettingDelivery, session: [SettingID: SettingValue]) async -> [SettingID: SettingValue] {
        var values: [SettingID: SettingValue] = [:]
        for definition in await definitions(for: title) where definition.delivery == delivery {
            var layers = await layers(of: definition.id, for: title)
            layers[.session] = session[definition.id]
            values[definition.id] = definition.resolve(layers, on: deviceClass).value
        }
        return values
    }

    public nonisolated func changes() -> AsyncStream<SettingID> {
        hub.subscribe()
    }

    private func layers(of setting: SettingID, for title: TitleID?) async -> [SettingLayer: SettingValue] {
        let synced = await world.records(SettingChoice.self, of: person).filter {
            $0.setting == setting && ($0.layer == .person || $0.layer == .deviceClass(deviceClass))
        }
        var layers: [SettingLayer: SettingValue] = [:]
        for layer in SettingLayer.allCases {
            let global = Self.key(setting, nil)
            let game = title.map { Self.key(setting, $0) }
            switch layer {
            case .person, .deviceClass:
                let candidates = synced.filter { $0.layer.layer == layer }
                layers[layer] = (candidates.first { title != nil && $0.title == title && $0.value != nil } ?? candidates.first { $0.title == nil })?.value
            default:
                layers[layer] = game.flatMap { local[layer]?[$0] } ?? local[layer]?[global]
            }
        }
        return layers
    }

    private static func key(_ setting: SettingID, _ title: TitleID?) -> String {
        "\(setting)/\(title?.rawValue ?? "*")"
    }
}
