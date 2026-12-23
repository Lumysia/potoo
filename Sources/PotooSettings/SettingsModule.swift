import struct BurrowCore.AppData
import struct BurrowCore.LatestRecords
import Foundation
import GRDB
import PotooBurrow
import PotooInterface

/// The settings registry and layered values of one device, kept in the module's own tables.
/// Registrations persist, so a game's settings stay listed after a restart until its registrant
/// replaces them. The person and device-class layers sync to the person's devices once Burrow
/// is attached; until then their writes wait in the outbox.
public actor SettingsModule: SettingsStore {
    private static let log = Log("settings")

    private let database: any DatabaseWriter
    private let deviceClass: DeviceClass
    private let hub = EventHub<SettingID>()
    private let records: RecordSync
    private var inbound: Task<Void, Never>?

    public init(database: any DatabaseWriter, deviceClass: DeviceClass) throws(Reason) {
        self.database = database
        self.deviceClass = deviceClass
        records = RecordSync(SettingsTables.outbox, in: database)
        do {
            try SettingsTables.migrator().migrate(database)
        } catch {
            throw Reason(error)
        }
    }

    public func register(_ definitions: [SettingDefinition], from source: String, for title: TitleID?) async {
        let titleKey = SettingsTables.titleKey(title)
        let written: Void? = await Self.log.attempt("register source=\(source)") {
            try await database.write { db in
                if definitions.isEmpty {
                    try db.execute(sql: "DELETE FROM \(SettingsTables.registration) WHERE source = ? AND title = ?", arguments: [source, titleKey])
                } else {
                    try Self.write(definitions, source: source, titleKey: titleKey, in: db)
                }
            }
        }
        guard written != nil else { return }
        definitions.forEach { hub.send($0.id) }
    }

    public func register(_ definitions: [TitleID?: [SettingDefinition]], from source: String) async {
        let wanted = Dictionary(uniqueKeysWithValues: definitions.filter { !$0.value.isEmpty }.map { (SettingsTables.titleKey($0.key), $0.value) })
        let changed = await Self.log.attempt("register source=\(source)") { try await database.write { db -> Set<SettingID> in
            let rows = try Row.fetchAll(db, sql: "SELECT title, definitions FROM \(SettingsTables.registration) WHERE source = ?", arguments: [source])
            let before = Dictionary(uniqueKeysWithValues: rows.map { row in
                (row["title"] as String, (try? Wire.decode([SettingDefinition].self, from: row["definitions"] as Data)) ?? [])
            })
            for title in before.keys where wanted[title] == nil {
                try db.execute(sql: "DELETE FROM \(SettingsTables.registration) WHERE source = ? AND title = ?", arguments: [source, title])
            }
            var changed: Set<SettingID> = []
            for title in Set(before.keys).union(wanted.keys).sorted() where before[title] != wanted[title] {
                if let definitions = wanted[title] { try Self.write(definitions, source: source, titleKey: title, in: db) }
                changed.formUnion([before[title], wanted[title]].compactMap { $0 }.joined().map(\.id))
            }
            return changed
        } } ?? []
        changed.forEach { hub.send($0) }
    }

    private static func write(_ definitions: [SettingDefinition], source: String, titleKey: String, in db: Database) throws {
        try db.execute(
            sql: "INSERT INTO \(SettingsTables.registration) (source, title, definitions) VALUES (?, ?, ?) ON CONFLICT(source, title) DO UPDATE SET definitions = excluded.definitions",
            arguments: [source, titleKey, try Wire.encode(definitions)]
        )
    }

    public func definitions(for title: TitleID?) async -> [SettingDefinition] {
        let registered = await Self.log.attempt("read-registrations") { try await registrations(for: title) } ?? []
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
        if title != nil, definition.scope == .global || definition.scope == .app { throw .settingGlobalOnly }
        if let value, !definition.accepts(value) { throw .settingValueInvalid }

        let layerClass = layer == .deviceClass ? deviceClass : nil
        let below = await layersBelow(layer, of: setting, for: title)
        let games = title == nil ? await everyRegistration(of: setting) : []
        let stored = value.flatMap { value in ([definition] + games).allSatisfy { $0.resolve(below, on: deviceClass).value == value } ? nil : value }
        let synced = Self.synced(layer, deviceClass: deviceClass)
        do {
            try await database.write { db in
                if let stored {
                    try StoredValue(setting: setting, title: title, layer: layer, deviceClass: layerClass, value: stored).write(db)
                } else {
                    try StoredValue.delete(setting, title: title, layer: layer, deviceClass: layerClass, in: db)
                }
                if let synced {
                    try SettingsTables.outbox.write(SettingChoice(setting: setting, title: title, layer: synced, value: stored), in: db)
                }
            }
        } catch {
            throw Reason(error)
        }
        hub.send(setting)
        if synced != nil { await records.send() }
    }

    /// Starts syncing the person and device-class layers through Burrow: hands over what waited
    /// and takes in the other devices' choices from then on.
    public func connect(_ data: AppData) async {
        records.connect(data)
        inbound?.cancel()
        inbound = Task { [weak self] in
            for await _ in data.changes(in: LatestRecords<String, SettingChoice>(SettingChoice.self)) {
                await self?.absorb()
            }
        }
        await records.send()
        await absorb()
    }

    public func disconnect() {
        inbound?.cancel()
        inbound = nil
        records.disconnect()
    }

    /// Takes in the other devices' choices.
    private func absorb() async {
        await records.receive { data in
            try await data.values(in: LatestRecords<String, SettingChoice>(SettingChoice.self))
        } adopt: { choices, fence in
            let changed = try await database.write { db in
                var changed: Set<SettingID> = []
                for (key, choice) in choices where key == choice.recordKey {
                    guard try SettingsTables.outbox.mayAdopt(SettingChoice.self, key: key, since: fence, in: db) else { continue }
                    let layerClass: DeviceClass? = if case .deviceClass(let deviceClass) = choice.layer { deviceClass } else { nil }
                    let known = try StoredValue.value(of: choice.setting, title: choice.title, layer: choice.layer.layer, deviceClass: layerClass, in: db)
                    guard known != choice.value else { continue }
                    if let value = choice.value {
                        try StoredValue(setting: choice.setting, title: choice.title, layer: choice.layer.layer, deviceClass: layerClass, value: value).write(db)
                    } else {
                        try StoredValue.delete(choice.setting, title: choice.title, layer: choice.layer.layer, deviceClass: layerClass, in: db)
                    }
                    changed.insert(choice.setting)
                }
                return changed
            }
            changed.forEach { hub.send($0) }
        }
    }

    private static func synced(_ layer: SettingLayer, deviceClass: DeviceClass) -> SyncedSettingLayer? {
        switch layer {
        case .person: .person
        case .deviceClass: .deviceClass(deviceClass)
        default: nil
        }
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
        return await everyRegistration(of: setting).first
    }

    private func everyRegistration(of setting: SettingID) async -> [SettingDefinition] {
        (await Self.log.attempt("read-registrations") { try await registrations(for: nil, everyTitle: true) } ?? []).flatMap(\.1).filter { $0.id == setting && $0.scope != .game }
    }

    private func registrations(for title: TitleID?, everyTitle: Bool = false) async throws -> [(TitleID?, [SettingDefinition])] {
        let titleKeys = [SettingsTables.allGames] + (title.map { [$0.rawValue] } ?? [])
        let filter = everyTitle ? "" : "WHERE title IN (\(titleKeys.map { _ in "?" }.joined(separator: ",")))"
        let rows = try await database.read { db in
            try Row.fetchAll(db, sql: "SELECT source, title, definitions FROM \(SettingsTables.registration) \(filter) ORDER BY position", arguments: everyTitle ? [] : StatementArguments(titleKeys))
                .map { row in (row["source"] as String, row["title"] as String, row["definitions"] as Data) }
        }
        let forTheGame = Set(rows.filter { $0.1 == title?.rawValue }.map(\.0))
        return try rows.filter { everyTitle || $0.1 != SettingsTables.allGames || !forTheGame.contains($0.0) }.map { _, key, definitions in
            (key == SettingsTables.allGames ? nil : TitleID(key), try Wire.decode([SettingDefinition].self, from: definitions))
        }
    }

    private func stored(_ setting: SettingID) async -> [StoredValue] {
        await Self.log.attempt("read-value") {
            try await database.read { db in
                try Row.fetchAll(db, sql: "SELECT * FROM \(SettingsTables.value) WHERE setting = ?", arguments: [setting.rawValue]).compactMap { row in
                    Self.log.attempt("decode setting=\(setting.rawValue)") { try StoredValue(row: row) }
                }
            }
        } ?? []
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
