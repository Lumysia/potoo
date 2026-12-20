import Foundation
import Observation
import PotooInterface
import PotooSettings

@Observable
public final class SettingsModel {
    public let title: TitleID?
    /// The settings the running game takes at once, when this page adjusts it: only these show,
    /// and each change also goes to the game.
    public let live: Set<SettingID>?
    public private(set) var page: SettingsPage?
    /// The latest point at which the changes made on this page take effect, once one of them
    /// doesn't apply at once.
    public private(set) var pendingEffect: SettingEffect?
    public var failure: Reason?

    private let services: AppServices

    public init(title: TitleID?, live: Set<SettingID>? = nil, services: AppServices) {
        self.title = title
        self.live = live
        self.services = services
        amiibo = live == nil ? title.flatMap { title in services.amiibo.map { AmiiboModel(title: title, library: $0, games: services.library) } } : nil
    }

    /// The game's cheats page, on a game's own settings where cheats exist. In a running game
    /// the in-game menu has it as a row of its own, not among the adjustments.
    public var cheats: CheatsModel? {
        guard live == nil, let title, let library = services.cheats else { return nil }
        return CheatsModel(title: title, library: library, services: services)
    }

    /// The game's saves page, on a game's own settings outside a game.
    public var saves: SavesModel? {
        guard let title, live == nil else { return nil }
        return SavesModel(title: title, services: services)
    }

    /// The game's mods page, on a game's own settings outside a game: a mod takes effect at the
    /// next start at the earliest.
    public var mods: ModsModel? {
        guard let title, live == nil else { return nil }
        return ModsModel(title: title, services: services)
    }

    /// The amiibo page with this game's figures first, on a game's own settings outside a game.
    /// While the game runs beside the app (a game in its own window) the page holds amiibo to its
    /// reader; in a game that fills the screen its menu has Scan Amiibo, and a game in its own window lists the collection in its Amiibo menu.
    public let amiibo: AmiiboModel?

    /// Find a Value for this game while it runs beside the app (a game in its own window); in a
    /// game that fills the screen its menu has the page.
    public private(set) var valueSearch: ValueSearchModel?

    /// Keeps `valueSearch` and the amiibo page's reader to whether this game is the one running now.
    public func followSession() async {
        guard let title, live == nil else { return }
        let changes = services.sessions.changes()
        await findRunningGame(of: title)
        for await change in changes {
            switch change {
            case .playable, .ended: await findRunningGame(of: title)
            case .started, .overlayRequested: break
            }
        }
    }

    private func findRunningGame(of title: TitleID) async {
        let session = await services.sessions.current().flatMap { $0.title == title ? $0 : nil }
        if session?.capabilities.contains(.amiibo) == true {
            let sessions = services.sessions
            amiibo?.reader = { file async throws(Reason) in try await sessions.scanAmiibo(file) }
        } else {
            amiibo?.reader = nil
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
        let built = await SettingsPage.build(from: services.settings, for: title, keepingPlacesOf: page)
        page = live.map(built.limited) ?? built
    }

    public func set(_ row: SettingsPage.Row, to value: SettingValue) async {
        guard let layer = Self.layer(toChange: row) else { return }
        failure = await attempt { try await self.services.settings.set(row.definition.id, to: value, layer: layer, for: self.title) }
        await applied(row)
    }

    public func reset(_ row: SettingsPage.Row) async {
        failure = await attempt { try await self.services.settings.set(row.definition.id, to: nil, layer: row.resolved.layer, for: self.title) }
        await applied(row)
    }

    private func applied(_ row: SettingsPage.Row) async {
        noteEffect(of: row)
        await reload()
        guard failure == nil, live != nil, let value = await services.settings.value(of: row.definition.id, for: title)?.value else { return }
        failure = await attempt { try await self.services.sessions.applyLive(value, to: row.definition.id) }
    }

    private func noteEffect(of row: SettingsPage.Row) {
        guard failure == nil, live == nil else { return }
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
