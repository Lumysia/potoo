import SwiftUI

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
}
