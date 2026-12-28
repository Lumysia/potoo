import Foundation
import Observation
import PotooInterface
import PotooSettings

@Observable
public final class SettingsModel {
    public let title: TitleID?
    public let live: Set<SettingID>?
    public private(set) var page: SettingsPage?
    public private(set) var pendingEffect: SettingEffect?
    public var failure: Reason?

    private let services: AppServices
    private let figures: AmiiboModel?
    private var capabilities: Set<Capability> = []

    public init(title: TitleID?, live: Set<SettingID>? = nil, services: AppServices) {
        self.title = title
        self.live = live
        self.services = services
        figures = live == nil ? title.flatMap { title in services.amiibo.map { AmiiboModel(title: title, library: $0, games: services.library) } } : nil
    }

    public var cheats: CheatsModel? {
        guard live == nil, capabilities.contains(.cheats), let title, let library = services.cheats else { return nil }
        return CheatsModel(title: title, library: library, services: services)
    }

    public var saves: SavesModel? {
        guard let title, live == nil else { return nil }
        return SavesModel(title: title, services: services)
    }

    public var mods: ModsModel? {
        guard let title, live == nil else { return nil }
        return ModsModel(title: title, services: services)
    }

    public var amiibo: AmiiboModel? { capabilities.contains(.amiibo) ? figures : nil }

    public private(set) var valueSearch: ValueSearchModel?

    public func followSession() async {
        guard let title, live == nil else { return }
        let changes = services.sessions.changes()
        await findRunningGame(of: title)
        for await change in changes {
            switch change {
            case .playable, .ended: await findRunningGame(of: title)
            case .started, .overlayRequested, .modsNotStarted: break
            }
        }
    }

    private func findRunningGame(of title: TitleID) async {
        capabilities = await services.capabilities(of: title) ?? []
        let session = await services.sessions.current().flatMap { $0.title == title ? $0 : nil }
        if session?.capabilities.contains(.amiibo) == true {
            let sessions = services.sessions
            figures?.reader = { file async throws(Reason) in try await sessions.scanAmiibo(file) }
        } else {
            figures?.reader = nil
        }
        guard session != nil, let search = await services.sessions.valueSearch() else {
            valueSearch = nil
            return
        }
        if valueSearch == nil { valueSearch = ValueSearchModel(title: title, search: search, services: services) }
    }

    public func follow() async {
        let changes = services.settings.changes()
        await reload()
        for await _ in changes {
            await reload()
        }
    }

    public func reload() async {
        let built = await SettingsPage.build(from: services.settings, for: title)
        page = live.map(built.limited) ?? built
    }

    public func set(_ row: SettingsPage.Row, to value: SettingValue) async {
        guard let layer = Self.layer(toChange: row) else { return }
        await change(row, to: value, layer: layer)
    }

    public func reset(_ row: SettingsPage.Row) async {
        await change(row, to: nil, layer: row.resolved.layer)
    }

    private func change(_ row: SettingsPage.Row, to value: SettingValue?, layer: SettingLayer) async {
        failure = await attempt { try await self.services.settings.set(row.definition.id, to: value, layer: layer, for: self.title) }
        let isSaved = failure == nil
        if isSaved { noteEffect(of: row) }
        await reload()
        guard isSaved, live != nil, let value = await services.settings.value(of: row.definition.id, for: title)?.value else { return }
        failure = await attempt { try await self.services.sessions.applyLive(value, to: row.definition.id) }
    }

    private func noteEffect(of row: SettingsPage.Row) {
        guard live == nil else { return }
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
