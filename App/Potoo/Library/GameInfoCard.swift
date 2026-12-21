import SwiftUI

/// A titled box on a game's or a room's page: the system's group box, which a phone draws as a
/// card with its title inside and a Mac as a box under its title.
struct GameInfoCard<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        GroupBox {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(title)
                .accessibilityAddTraits(.isHeader)
        }
    }
}
