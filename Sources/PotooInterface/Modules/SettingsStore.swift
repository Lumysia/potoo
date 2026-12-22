import Foundation

/// The settings registry and layered values. Anyone registers settings; the screen draws them
/// by kind; each registrant delivers its own values.
public protocol SettingsStore: Sendable {
    /// Replaces what `source` registered for `title` (nil: for every game) with `definitions`.
    func register(_ definitions: [SettingDefinition], from source: String, for title: TitleID?) async
    /// Replaces everything `source` registered, for every game (nil) and for single games.
    func register(_ definitions: [TitleID?: [SettingDefinition]], from source: String) async
    /// The settings that apply to a game (nil: the global settings page). What a source
    /// registered for the game itself stands in place of what it registered for every game.
    func definitions(for title: TitleID?) async -> [SettingDefinition]
    func value(of setting: SettingID, for title: TitleID?) async -> ResolvedSetting?
    /// Sets or, with nil, clears one layer's value. Only values that differ from the layer
    /// below are kept, so changed defaults flow through.
    func set(_ setting: SettingID, to value: SettingValue?, layer: SettingLayer, for title: TitleID?) async throws(Reason)
    /// The values a session uses for settings delivered to `delivery`, with session-only
    /// changes (such as a room's required values) applied on top.
    func resolve(for title: TitleID, delivery: SettingDelivery, session: [SettingID: SettingValue]) async -> [SettingID: SettingValue]
    func changes() -> AsyncStream<SettingID>
}
