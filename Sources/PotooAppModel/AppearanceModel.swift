import Observation
import PotooInterface

public enum AccentTheme: String, CaseIterable, Sendable {
    case system, persimmon, plum, rose, teal, graphite

    public static let setting: SettingID = "app.appearance.accent"

    public static let definition = SettingDefinition(
        id: setting,
        kind: .custom("accent"),
        title: "Accent Color",
        group: "Appearance",
        defaultValue: Varying(.string(AccentTheme.system.rawValue)),
        scope: .app,
        layers: [.person],
        effect: .immediately,
        delivery: .module
    )

    /// A theme this version doesn't know, chosen in a newer app on another device, is the system's.
    public init(_ value: SettingValue?) {
        guard case .string(let name)? = value, let theme = AccentTheme(rawValue: name) else {
            self = .system
            return
        }
        self = theme
    }
}

@Observable
public final class AppearanceModel {
    public private(set) var accent: AccentTheme = .system
    public var failure: Reason?

    private let settings: any SettingsStore

    public init(settings: any SettingsStore) {
        self.settings = settings
    }

    public func follow() async {
        let changes = settings.changes()
        await reload()
        for await setting in changes where setting == AccentTheme.setting {
            await reload()
        }
    }

    public func reload() async {
        accent = AccentTheme(await settings.value(of: AccentTheme.setting, for: nil)?.value)
    }

    public func choose(_ theme: AccentTheme) async {
        accent = theme
        let value: SettingValue? = theme == .system ? nil : .string(theme.rawValue)
        failure = await attempt { try await self.settings.set(AccentTheme.setting, to: value, layer: .person, for: nil) }
        await reload()
    }
}
