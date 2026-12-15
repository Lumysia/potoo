import SwiftUI

/// Every settings-like page (settings, Me, identity, rooms, a game's page, devices): Apple's
/// grouped form, which is inset grouped on iPhone and iPad and the System Settings look on the Mac.
/// Content lists (library, chats, downloads) stay plain lists.
struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.isOnGlass) private var isOnGlass

    var body: some View {
        Form { content.listRowBackground(isOnGlass ? Rectangle().fill(.fill.tertiary) : nil) }
            .formStyle(.grouped)
            .reportsContentHeight()
    }
}

extension EnvironmentValues {
    /// Whether the forms inside sit on a panel of Liquid Glass (the in-game menu), where their
    /// rows are a translucent fill that lets the glass show instead of an opaque card.
    @Entry var isOnGlass = false
}
