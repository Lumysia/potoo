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
        guard let layer = Self.writableLayer(of: row.definition) else { return }
        failure = await attempt { try await self.services.settings.set(row.definition.id, to: value, layer: layer, for: self.title) }
        await reload()
    }

    public func reset(_ row: SettingsPage.Row) async {
        failure = await attempt { try await self.services.settings.set(row.definition.id, to: nil, layer: row.resolved.layer, for: self.title) }
        await reload()
    }

    public static func writableLayer(of definition: SettingDefinition) -> SettingLayer? {
        [.person, .deviceClass, .device].first(where: definition.layers.contains)
    }
}
