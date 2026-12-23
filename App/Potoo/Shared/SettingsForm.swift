import SwiftUI

/// Every settings-like page (settings, Me, identity, devices): Apple's
/// grouped form, which is inset grouped on iPhone and iPad and the System Settings look on the Mac,
/// whose `PageLink`s push their pages (`pageLinks`).
/// Content lists (library, chats, downloads) stay plain lists.
struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.isOnGlass) private var isOnGlass

    var body: some View {
        Form { content.listRowBackground(isOnGlass ? Rectangle().fill(.fill.tertiary) : nil) }
            .formStyle(.grouped)
            .reportsContentHeight()
            .pageLinks()
    }
}

extension View {
    /// On a panel of Liquid Glass, a pushed page keeps its bar and background clear so the glass
    /// is all there is behind it; anywhere else it stays as it is.
    func followsGlass() -> some View {
        modifier(FollowsGlass())
    }
}

private struct FollowsGlass: ViewModifier {
    @Environment(\.isOnGlass) private var isOnGlass

    func body(content: Content) -> some View {
        #if os(iOS)
        if isOnGlass {
            content
                .navigationBarTitleDisplayMode(.inline)
                .containerBackground(.clear, for: .navigation)
                .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension EnvironmentValues {
    /// Whether the forms inside sit on a panel of Liquid Glass (the in-game menu), where their
    /// rows are a translucent fill that lets the glass show instead of an opaque card.
    @Entry var isOnGlass = false
}
