import SwiftUI

struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { content.cardRowBackground() }
            .formStyle(.grouped)
            .cardRowsBackdrop()
            .reportsContentHeight()
            .pageLinks()
    }
}

extension View {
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
    @Entry var isOnGlass = false
    @Entry var isOverArt = false
}

extension View {
    func cardRowBackground() -> some View {
        modifier(CardRowBackground())
    }

    func cardRowsBackdrop() -> some View {
        modifier(CardRowsBackdrop())
    }
}

private struct CardRowBackground: ViewModifier {
    @Environment(\.isOnGlass) private var isOnGlass
    @Environment(\.isOverArt) private var isOverArt

    func body(content: Content) -> some View {
        if isOnGlass {
            content.listRowBackground(Rectangle().fill(isOverArt ? Theme.artRow : Theme.glassRow))
        } else {
            content
        }
    }
}

private struct CardRowsBackdrop: ViewModifier {
    @Environment(\.isOnGlass) private var isOnGlass

    func body(content: Content) -> some View {
        #if os(iOS)
        content.scrollContentBackground(isOnGlass ? .hidden : .automatic)
        #else
        content
        #endif
    }
}
