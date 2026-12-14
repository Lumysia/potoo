import Foundation
import Observation
import PotooInterface
import PotooSettings

@Observable
public final class SettingsModel {
    public let title: TitleID?
    public private(set) var page: SettingsPage?
    /// The latest point at which the changes made on this page take effect, once one of them
    /// doesn't apply at once.
    public private(set) var pendingEffect: SettingEffect?
    public var failure: Reason?

    private let services: AppServices

    public init(title: TitleID?, services: AppServices) {
        self.title = title
        self.services = services
    }

    public func follow() async {
        let changes = services.settings.changes()
        await reload()
        for await _ in changes {
            await reload()
        }
    }

    public func reload() async {
        page = await SettingsPage.build(from: services.settings, for: title, keepingPlacesOf: page)
    }

    public func set(_ row: SettingsPage.Row, to value: SettingValue) async {
        guard let layer = Self.layer(toChange: row) else { return }
        failure = await attempt { try await self.services.settings.set(row.definition.id, to: value, layer: layer, for: self.title) }
        noteEffect(of: row)
        await reload()
    }

    public func reset(_ row: SettingsPage.Row) async {
        failure = await attempt { try await self.services.settings.set(row.definition.id, to: nil, layer: row.resolved.layer, for: self.title) }
        noteEffect(of: row)
        await reload()
    }

    private func noteEffect(of row: SettingsPage.Row) {
        guard failure == nil else { return }
        switch (pendingEffect, row.definition.effect) {
        case (_, .immediately), (.rebuild, _): break
        default: pendingEffect = row.definition.effect
        }
    }

    public static func writableLayer(of definition: SettingDefinition) -> SettingLayer? {
        choiceLayers.first(where: definition.layers.contains)
    }

    static func layer(toChange row: SettingsPage.Row) -> SettingLayer? {
        choiceLayers.contains(row.resolved.layer) ? row.resolved.layer : writableLayer(of: row.definition)
    }

    private static let choiceLayers: [SettingLayer] = [.person, .deviceClass, .device]
}
