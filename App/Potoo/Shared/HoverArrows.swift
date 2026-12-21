import SwiftUI

extension View {
    func hoverArrows(canGoBack: Bool, canGoForward: Bool, goBack: @escaping () -> Void, goForward: @escaping () -> Void) -> some View {
        modifier(HoverArrows(canGoBack: canGoBack, canGoForward: canGoForward, goBack: goBack, goForward: goForward))
    }
}

private struct HoverArrows: ViewModifier {
    let canGoBack: Bool
    let canGoForward: Bool
    let goBack: () -> Void
    let goForward: () -> Void
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                HStack {
                    if canGoBack { arrow("chevron.backward", title: "Previous", action: goBack) }
                    Spacer(minLength: 0)
                    if canGoForward { arrow("chevron.forward", title: "Next", action: goForward) }
                }
                .padding(.horizontal, 12)
                .opacity(isHovering ? 1 : 0)
                .allowsHitTesting(isHovering)
            }
            .onHover { isHovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isHovering)
    }

    private func arrow(_ symbol: String, title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .fontWeight(.semibold)
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.large)
    }
}
