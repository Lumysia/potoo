import PotooAppModel
import SwiftUI

nonisolated enum Theme {
    static let destructive = Color("RoleDestructive")
    static let failure = destructive
    static let warning = Color("RoleWarning")
    static let success = Color("RoleSuccess")
    static let online = success
    static let playing = Color("RolePlaying")
    static let mute = Color("RoleMute")
    static let unread = Color("RoleUnread")
    static let badge = destructive
    static let favorite = Color("RoleFavorite")
    static let like = Color("RoleLike")
    static let reply = unread
    static let neutral = Color.primary
    static let onFill = Color.white
    static let scrim = Color.black
    static let shadow = Color.black
    static let placeholder = Color.gray

    static func card(onGlass: Bool) -> CardFill {
        CardFill(isOnGlass: onGlass)
    }
}

nonisolated struct CardFill: ShapeStyle {
    let isOnGlass: Bool

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        if environment.accessibilityReduceTransparency || environment.colorSchemeContrast == .increased {
            return AnyShapeStyle(Self.solid)
        }
        return isOnGlass ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.fill.quaternary)
    }

    #if os(macOS)
    private static let solid = Color(nsColor: .controlBackgroundColor)
    #else
    private static let solid = Color(uiColor: .secondarySystemGroupedBackground)
    #endif
}

extension AccentTheme {
    var color: Color? {
        switch self {
        case .system: nil
        case .persimmon: Color("AccentPersimmon")
        case .plum: Color("AccentPlum")
        case .rose: Color("AccentRose")
        case .teal: Color("AccentTeal")
        case .graphite: Color("AccentGraphite")
        }
    }

    /// `Color.accentColor` follows the tint the chosen theme sets, so Default reads the platform's
    /// accent from the system.
    var swatch: Color {
        if let color { return color }
        #if os(macOS)
        return Color(nsColor: .controlAccentColor)
        #else
        return Color("AccentColor")
        #endif
    }

    var name: LocalizedStringResource {
        switch self {
        case .system: "Default"
        case .persimmon: "Persimmon"
        case .plum: "Plum"
        case .rose: "Rose"
        case .teal: "Teal"
        case .graphite: "Graphite"
        }
    }
}

extension View {
    func chosenAccent(_ appearance: AppearanceModel?) -> some View {
        modifier(ChosenAccent(appearance: appearance))
    }
}

private struct ChosenAccent: ViewModifier {
    let appearance: AppearanceModel?

    func body(content: Content) -> some View {
        content
            .tint(appearance?.accent.color)
            .listItemTint(appearance?.accent.color)
    }
}

extension View {
    func neutralButton() -> some View {
        buttonStyle(.bordered).tint(Theme.neutral)
    }
}
