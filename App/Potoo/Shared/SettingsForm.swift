import SwiftUI

/// Every settings-like page (settings, Me, identity, rooms, a game's page, devices): Apple's
/// grouped form, which is inset grouped on iPhone and iPad and the System Settings look on the Mac.
/// Content lists (library, chats, downloads) stay plain lists.
struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .reportsContentHeight()
    }
}
