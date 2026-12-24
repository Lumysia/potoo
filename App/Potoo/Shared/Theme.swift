import PotooAppModel
import SwiftUI

nonisolated enum Theme {
    static let destructive = Color.red
    static let failure = Color.red
    static let warning = Color.orange
    static let success = Color.green
    static let online = Color.green
    static let playing = Color("Playing")
    static let mute = Color.indigo
    static let unread = Color.blue
    static let badge = Color.red
    static let favorite = Color.yellow
    static let like = Color.red
    static let reply = Color.blue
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
        return Color(uiColor: .systemBlue)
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
