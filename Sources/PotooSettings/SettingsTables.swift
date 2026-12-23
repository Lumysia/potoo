import Foundation
import GRDB
import PotooBurrow
import PotooInterface

enum SettingsTables {
    static let registration = "settings_registration"
    static let value = "settings_value"
    static let allGames = ""

    static let outbox = RecordOutbox(module: "settings", kinds: [SettingChoice.self])

    static func migrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("settings.v1") { db in
            try outbox.create(in: db)
            try db.create(table: registration) { table in
                table.autoIncrementedPrimaryKey("position")
                table.column("source", .text).notNull()
                table.column("title", .text).notNull()
                table.column("definitions", .blob).notNull()
                table.uniqueKey(["source", "title"])
            }
            try db.create(table: value) { table in
                table.column("setting", .text).notNull()
                table.column("title", .text).notNull()
                table.column("layer", .integer).notNull()
                table.column("deviceClass", .text).notNull()
                table.column("value", .blob).notNull()
                table.primaryKey(["setting", "title", "layer", "deviceClass"])
            }
        }
        return migrator
    }

    static func titleKey(_ title: TitleID?) -> String {
        title?.rawValue ?? allGames
    }
}

struct StoredValue: Hashable {
    var setting: SettingID
    var title: TitleID?
    var layer: SettingLayer
    var deviceClass: DeviceClass?
    var value: SettingValue

    init(setting: SettingID, title: TitleID?, layer: SettingLayer, deviceClass: DeviceClass?, value: SettingValue) {
        self.setting = setting
        self.title = title
        self.layer = layer
        self.deviceClass = deviceClass
        self.value = value
    }

    init(row: Row) throws {
        let titleKey: String = row["title"]
        let classKey: String = row["deviceClass"]
        guard let layer = SettingLayer(rawValue: row["layer"]) else { throw Reason.malformed.with(["table": SettingsTables.value]) }
        self.init(
            setting: SettingID(row["setting"] as String),
            title: titleKey == SettingsTables.allGames ? nil : TitleID(titleKey),
            layer: layer,
            deviceClass: classKey.isEmpty ? nil : DeviceClass(rawValue: classKey),
            value: try Wire.decode(SettingValue.self, from: row["value"])
        )
    }

    func write(_ db: Database) throws {
        try db.execute(
            sql: "INSERT OR REPLACE INTO \(SettingsTables.value) (setting, title, layer, deviceClass, value) VALUES (?, ?, ?, ?, ?)",
            arguments: [setting.rawValue, SettingsTables.titleKey(title), layer.rawValue, deviceClass?.rawValue ?? "", try Wire.encode(value)]
        )
    }

    static func value(of setting: SettingID, title: TitleID?, layer: SettingLayer, deviceClass: DeviceClass?, in db: Database) throws -> SettingValue? {
        try Data.fetchOne(
            db,
            sql: "SELECT value FROM \(SettingsTables.value) WHERE setting = ? AND title = ? AND layer = ? AND deviceClass = ?",
            arguments: [setting.rawValue, SettingsTables.titleKey(title), layer.rawValue, deviceClass?.rawValue ?? ""]
        ).map { try Wire.decode(SettingValue.self, from: $0) }
    }

    static func delete(_ setting: SettingID, title: TitleID?, layer: SettingLayer, deviceClass: DeviceClass?, in db: Database) throws {
        try db.execute(
            sql: "DELETE FROM \(SettingsTables.value) WHERE setting = ? AND title = ? AND layer = ? AND deviceClass = ?",
            arguments: [setting.rawValue, SettingsTables.titleKey(title), layer.rawValue, deviceClass?.rawValue ?? ""]
        )
    }
}
