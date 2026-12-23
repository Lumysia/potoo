import SwiftUI

/// How what a keyboard's or a controller's focus is on shows it. A card (a banner, a cover, a
/// post) lifts: it grows a little, brightens and casts a deeper shadow, as focus does on Apple TV
/// and in Games. A small control (a round button, a row of a menu) gets a ring in the label
/// colour, never the accent, which on a card read as a stray coloured border.
enum FocusLook {
    case lift
    case ring(FocusRingShape)
}

/// The outline a focus ring follows: a rounded rectangle with the corner radius of what it goes
/// around, a capsule around a capsule button, or a circle around a round control.
enum FocusRingShape {
    case rounded(CGFloat)
    case capsule
    case circle
}

extension View {
    /// Shows that focus is on this view while the screen shows its focus (`showsInputFocus`):
    /// only after the keys or a controller were used, and gone at the next click, scroll or touch.
    /// While a controller's focus is in the page's toolbar, only the toolbar shows it.
    func inputFocus(_ isFocused: Bool, _ look: FocusLook) -> some View {
        modifier(InputFocus(isFocused: isFocused, look: look))
    }
}

private struct InputFocus: ViewModifier {
    let isFocused: Bool
    let look: FocusLook
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.showsInputFocus) private var showsInputFocus
    @Environment(\.controllerBar) private var bar
    @Environment(\.isInControllerBar) private var isInBar
    @Environment(\.inputLayer) private var layer

    private static let gap: CGFloat = 3
    private static let width: CGFloat = 2.5
    private static let growth: CGFloat = 14

    private var isShown: Bool { isFocused && showsInputFocus && bar?.quiets(layer: layer, isInBar: isInBar) != true }

    func body(content: Content) -> some View {
        switch look {
        case .lift:
            let isShown = isShown
            let grows = !reduceMotion
            let growth = Self.growth
            content
                .visualEffect { view, proxy in
                    view.scaleEffect(isShown && grows ? 1 + min(0.06, growth / max(proxy.size.width, 1)) : 1)
                }
                .brightness(isShown ? 0.04 : 0)
                .shadow(color: Theme.shadow.opacity(isShown ? 0.32 : 0), radius: isShown ? 18 : 0, y: isShown ? 10 : 0)
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: isShown)
        case .ring(let shape):
            content.overlay {
                ring(shape)
                    .padding(-Self.gap - Self.width)
                    .opacity(isShown ? 1 : 0)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: isShown)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private func ring(_ shape: FocusRingShape) -> some View {
        switch shape {
        case .rounded(let radius):
            RoundedRectangle(cornerRadius: radius + Self.gap, style: .continuous)
                .strokeBorder(.primary, lineWidth: Self.width)
        case .capsule:
            Capsule()
                .strokeBorder(.primary, lineWidth: Self.width)
        case .circle:
            Circle()
                .strokeBorder(.primary, lineWidth: Self.width)
        }
    }
}
