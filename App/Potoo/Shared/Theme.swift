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
    static let secondaryButtonFill = Color.gray

    static let glassRow = GlassRowFill(isOverArt: false)
    static let artRow = GlassRowFill(isOverArt: true)
}

extension EnvironmentValues {
    @Entry var chosenAccent = Color.accentColor
}

nonisolated struct GlassRowFill: ShapeStyle {
    let isOverArt: Bool

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        if environment.accessibilityReduceTransparency || environment.colorSchemeContrast == .increased {
            return AnyShapeStyle(Self.solid)
        }
        return isOverArt ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(.fill.tertiary)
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

    var swatch: Color {
        color ?? Color("AccentColor")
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
        #if os(macOS)
        content
        #else
        content
            .tint(appearance?.accent.color)
            .listItemTint(appearance?.accent.color)
            .environment(\.chosenAccent, appearance?.accent.color ?? .accentColor)
        #endif
    }
}

extension View {
    func secondaryButton() -> some View {
        buttonStyle(SecondaryButtonStyle())
    }

    func neutralTint() -> some View {
        tint(Theme.neutral)
    }
}

private struct SecondaryButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SecondaryButton(configuration: configuration)
    }
}

private struct SecondaryButton: View {
    let configuration: PrimitiveButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.chosenAccent) private var accent

    var body: some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
                .fontWeight(.semibold)
                .foregroundStyle(labelStyle)
        }
        .buttonStyle(.bordered)
        .tint(Theme.secondaryButtonFill)
    }

    private var labelStyle: AnyShapeStyle {
        if !isEnabled { return AnyShapeStyle(.tertiary) }
        if configuration.role == .destructive { return AnyShapeStyle(Theme.destructive) }
        return AnyShapeStyle(accent)
    }
}
