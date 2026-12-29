import SwiftUI

enum FocusLook {
    case lift
    case ring(FocusRingShape)
}

enum FocusRingShape {
    case rounded(CGFloat)
    case capsule
    case circle
}

extension View {
    func inputFocus(_ isFocused: Bool, _ look: FocusLook) -> some View {
        modifier(InputFocus(isFocused: isFocused, look: look))
    }
}

private struct InputFocus: ViewModifier {
    let isFocused: Bool
    let look: FocusLook
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.showsInputFocus) private var showsInputFocus
    @Environment(\.controllerRegions) private var regions
    @Environment(\.inputLayer) private var layer

    private static let gap: CGFloat = 3
    private static let width: CGFloat = 2.5
    private static let growth: CGFloat = 14

    private var isShown: Bool { isFocused && showsInputFocus && !regions.quiets(layer: layer) }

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
