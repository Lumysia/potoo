import SwiftUI

/// A titled box on a game's or a room's page: its rows on a soft fill under a heading, as the Mac's grouped
/// boxes and a phone's grouped lists both read.
struct GameInfoCard<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.fill.tertiary, in: .rect(cornerRadius: 16))
        }
    }
}

/// A row of a box that does something when pressed: a symbol in the accent colour, its name and
/// a chevron when it leads to another screen.
struct CardRowButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    var showsChevron = false
    let action: () -> Void

    init(_ title: LocalizedStringKey, systemImage: String, showsChevron: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.showsChevron = showsChevron
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .foregroundStyle(.tint)
                    .frame(width: 22)
                Text(title)
                Spacer(minLength: 8)
                if showsChevron {
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
