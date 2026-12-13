import Foundation
import GRDB
import PotooInterface

/// The settings registry and layered values of one device, kept in the module's own tables.
/// Registrations persist, so a game's settings stay listed after a restart until its registrant
/// replaces them.
public actor SettingsModule: SettingsStore {
    private let database: any DatabaseWriter
    private let deviceClass: DeviceClass
    private let hub = EventHub<SettingID>()

    public init(database: any DatabaseWriter, deviceClass: DeviceClass) throws(Reason) {
        self.database = database
        self.deviceClass = deviceClass
        do {
            try SettingsTables.migrator().migrate(database)
        } catch {
            throw Reason(error)
        }
    }

    public func register(_ definitions: [SettingDefinition], from source: String, for title: TitleID?) async {
        let titleKey = SettingsTables.titleKey(title)
        do {
            let encoded = try Wire.encode(definitions)
            try await database.write { db in
                if definitions.isEmpty {
                    try db.execute(sql: "DELETE FROM \(SettingsTables.registration) WHERE source = ? AND title = ?", arguments: [source, titleKey])
                } else {
                    try db.execute(
                        sql: "INSERT INTO \(SettingsTables.registration) (source, title, definitions) VALUES (?, ?, ?) ON CONFLICT(source, title) DO UPDATE SET definitions = excluded.definitions",
                        arguments: [source, titleKey, encoded]
                    )
                }
            }
        } catch {
            return
        }
        definitions.forEach { hub.send($0.id) }
    }

    public func definitions(for title: TitleID?) async -> [SettingDefinition] {
        let registered = (try? await registrations(for: title)) ?? []
        var chosen: [SettingID: SettingDefinition] = [:]
        var order: [SettingID] = []
        for (definitionTitle, definitions) in registered {
            for definition in definitions where title != nil || definition.scope != .game {
                if chosen[definition.id] == nil { order.append(definition.id) }
                if chosen[definition.id] == nil || definitionTitle != nil { chosen[definition.id] = definition }
            }
        }
        return order.compactMap { chosen[$0] }
    }

    public func value(of setting: SettingID, for title: TitleID?) async -> ResolvedSetting? {
        guard let definition = await definition(setting, for: title) else { return nil }
        return definition.resolve(await layers(of: setting, for: title), on: deviceClass)
    }

    public func set(_ setting: SettingID, to value: SettingValue?, layer: SettingLayer, for title: TitleID?) async throws(Reason) {
        guard let definition = await definition(setting, for: title) else { throw .notFound }
        guard layer != .registered, layer != .session, definition.layers.contains(layer) else {
            throw Reason.settingLayerNotAllowed.with(["layer": String(describing: layer)])
        }
        if title != nil, definition.scope == .global { throw .settingGlobalOnly }
        if let value, !definition.accepts(value) { throw .settingValueInvalid }

        let layerClass = layer == .deviceClass ? deviceClass : nil
        let below = await layersBelow(layer, of: setting, for: title)
        let stored = value.flatMap { definition.resolve(below, on: deviceClass).value == $0 ? nil : $0 }
        do {
            try await database.write { db in
                if let stored {
                    try StoredValue(setting: setting, title: title, layer: layer, deviceClass: layerClass, value: stored).write(db)
                } else {
                    try StoredValue.delete(setting, title: title, layer: layer, deviceClass: layerClass, in: db)
                }
            }
        } catch {
            throw Reason(error)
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

    private func definition(_ setting: SettingID, for title: TitleID?) async -> SettingDefinition? {
        if let found = await definitions(for: title).first(where: { $0.id == setting }) { return found }
        guard title == nil else { return nil }
        let everyGame = (try? await registrations(for: nil, everyTitle: true)) ?? []
        return everyGame.lazy.flatMap(\.1).first { $0.id == setting && $0.scope != .game }
    }

    private func registrations(for title: TitleID?, everyTitle: Bool = false) async throws -> [(TitleID?, [SettingDefinition])] {
        let titleKeys = [SettingsTables.allGames] + (title.map { [$0.rawValue] } ?? [])
        let filter = everyTitle ? "" : "WHERE title IN (\(titleKeys.map { _ in "?" }.joined(separator: ",")))"
        let rows = try await database.read { db in
            try Row.fetchAll(db, sql: "SELECT title, definitions FROM \(SettingsTables.registration) \(filter) ORDER BY position", arguments: everyTitle ? [] : StatementArguments(titleKeys))
                .map { row in (row["title"] as String, row["definitions"] as Data) }
        }
        return try rows.map { key, definitions in
            (key == SettingsTables.allGames ? nil : TitleID(key), try Wire.decode([SettingDefinition].self, from: definitions))
        }
    }

    private func stored(_ setting: SettingID) async -> [StoredValue] {
        (try? await database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM \(SettingsTables.value) WHERE setting = ?", arguments: [setting.rawValue]).compactMap { try? StoredValue(row: $0) }
        }) ?? []
    }

    private func layers(of setting: SettingID, for title: TitleID?) async -> [SettingLayer: SettingValue] {
        Self.layers(await stored(setting), for: title, deviceClass: deviceClass)
    }

    private func layersBelow(_ layer: SettingLayer, of setting: SettingID, for title: TitleID?) async -> [SettingLayer: SettingValue] {
        let stored = await stored(setting)
        var below = Self.layers(stored, for: title, deviceClass: deviceClass).filter { $0.key < layer }
        if title != nil, let global = Self.layers(stored, for: nil, deviceClass: deviceClass)[layer] {
            below[layer] = global
        }
        return below
    }

    static func layers(_ stored: [StoredValue], for title: TitleID?, deviceClass: DeviceClass) -> [SettingLayer: SettingValue] {
        var layers: [SettingLayer: SettingValue] = [:]
        for value in stored where value.deviceClass == nil || value.deviceClass == deviceClass {
            if value.title == title {
                layers[value.layer] = value.value
            } else if value.title == nil, layers[value.layer] == nil {
                layers[value.layer] = value.value
            }
        }
        return layers
    }
}
