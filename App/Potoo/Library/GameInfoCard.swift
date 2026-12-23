import SwiftUI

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
