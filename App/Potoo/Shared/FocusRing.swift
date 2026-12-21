import SwiftUI

/// The outline a focus ring follows: a rounded rectangle with the corner radius of what it goes
/// around, or a circle around a round control.
enum FocusRingShape {
    case rounded(CGFloat)
    case circle
}

extension View {
    /// The accent ring around what a keyboard's or a controller's focus is on, a little outside
    /// its edge so it never covers the art, as the Library's grid first drew it. It shows only
    /// while the screen shows its focus (`showsInputFocus`), and follows the accent the player
    /// chose, as the system's own focus rings do.
    func focusRing(_ isFocused: Bool, _ shape: FocusRingShape) -> some View {
        modifier(FocusRing(isFocused: isFocused, shape: shape))
    }
}

private struct FocusRing: ViewModifier {
    let isFocused: Bool
    let shape: FocusRingShape
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.showsInputFocus) private var showsInputFocus

    private var isShown: Bool { isFocused && showsInputFocus }

    private static let gap: CGFloat = 3
    private static let width: CGFloat = 3

    func body(content: Content) -> some View {
        content.overlay {
            ring
                .padding(-Self.gap - Self.width)
                .opacity(isShown ? 1 : 0)
                .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: isShown)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var ring: some View {
        switch shape {
        case .rounded(let radius):
            RoundedRectangle(cornerRadius: radius + Self.gap, style: .continuous)
                .strokeBorder(.tint, lineWidth: Self.width)
        case .circle:
            Circle()
                .strokeBorder(.tint, lineWidth: Self.width)
        }
    }
}
