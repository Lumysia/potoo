import SwiftUI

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
        .backgroundStyle(Theme.card)
    }
}
