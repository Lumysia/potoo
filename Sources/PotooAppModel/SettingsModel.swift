import Foundation
import Observation
import PotooInterface
import PotooSettings

@Observable
public final class SettingsModel {
    public let title: TitleID?
    public private(set) var page: SettingsPage?
    public var failure: Reason?

    private let services: AppServices

    public init(title: TitleID?, services: AppServices) {
        self.title = title
        self.services = services
    }

    public func follow() async {
        await reload()
        for await _ in services.settings.changes() {
            await reload()
        }
    }

    public func reload() async {
        page = await SettingsPage.build(from: services.settings, for: title)
    }

    public func set(_ row: SettingsPage.Row, to value: SettingValue) async {
        guard let layer = Self.layer(toChange: row) else { return }
        failure = await attempt { try await self.services.settings.set(row.definition.id, to: value, layer: layer, for: self.title) }
        await reload()
    }

    public func reset(_ row: SettingsPage.Row) async {
        failure = await attempt { try await self.services.settings.set(row.definition.id, to: nil, layer: row.resolved.layer, for: self.title) }
        await reload()
    }

    public static func writableLayer(of definition: SettingDefinition) -> SettingLayer? {
        choiceLayers.first(where: definition.layers.contains)
    }

    /// A value chosen for this kind of device or this device alone is changed where it is, since
    /// a choice written under it would stay hidden.
    static func layer(toChange row: SettingsPage.Row) -> SettingLayer? {
        choiceLayers.contains(row.resolved.layer) ? row.resolved.layer : writableLayer(of: row.definition)
    }

    private static let choiceLayers: [SettingLayer] = [.person, .deviceClass, .device]
}
