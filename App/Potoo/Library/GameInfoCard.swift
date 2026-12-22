import SwiftUI

/// A titled box on a game's or a room's page: the system's group box, which a phone draws as a
/// card with its title inside and a Mac as a box under its title. On a panel of Liquid Glass it
/// takes the same soft fill a form's rows take there, so the glass still shows through.
struct GameInfoCard<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content
    @Environment(\.isOnGlass) private var isOnGlass

    var body: some View {
        if isOnGlass {
            box.backgroundStyle(.fill.tertiary)
        } else {
            box
        }
    }

    private var box: some View {
        GroupBox {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(title)
                .accessibilityAddTraits(.isHeader)
        }
    }
}
