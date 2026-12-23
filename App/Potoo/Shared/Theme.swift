import PotooAppModel
import SwiftUI

/// Every colour Potoo picks for itself, named by what it means. The accent is not here: views
/// draw it as `.tint`, which each window's root sets. Colours a person chose (a player's animal
/// colour, a device's ring) and colours taken from an id (a game without a cover, a group
/// without a photo) are data and are drawn as they are.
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
}

extension AccentTheme {
    /// The tint views draw with; nil keeps the platform's own accent.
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

    /// How the choice looks among the others. Default shows the platform's own accent, read from
    /// the system, since `Color.accentColor` follows the tint the chosen theme sets.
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
    /// Tints a window's views with the accent the player chose; before a player's part is
    /// open, the platform's own.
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
