import SwiftUI

enum GlassCircleLook: Equatable {
    case bar, action, prominent
}

extension View {
    /// The Mac draws a menu's label without the glass button style, so there a menu gets its glass
    /// from its own style.
    func glassCircle(side: CGFloat, look: GlassCircleLook = .bar) -> some View {
        modifier(GlassCircle(side: side, look: look))
    }

    func bareMenu() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }

    /// The Mac's own form button is a small push button that draws no role.
    @ViewBuilder
    func formRowButtons() -> some View {
        #if os(macOS)
        buttonStyle(FormRowButtonStyle())
        #else
        self
        #endif
    }
}

/// The Mac's button toggle draws its on state as a white disc whatever the tint.
struct GlassCircleToggleStyle: ToggleStyle {
    let side: CGFloat
    let color: Color

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        let button = Button { configuration.isOn.toggle() } label: {
            configuration.label
        }
        .accessibilityAddTraits(.isToggle)
        if configuration.isOn {
            button.glassCircle(side: side, look: .prominent).tint(color).accessibilityAddTraits(.isSelected)
        } else {
            button.glassCircle(side: side, look: .action)
        }
        #else
        let toggle = Toggle(configuration)
            .toggleStyle(.button)
            .modifier(GlassCircle(side: side, look: nil))
        if configuration.isOn {
            toggle.foregroundStyle(Theme.onFill).tint(color)
        } else {
            toggle.foregroundStyle(.tint)
        }
        #endif
    }
}

private struct GlassCircle: ViewModifier {
    let side: CGFloat
    let look: GlassCircleLook?
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        styled(content)
            .labelStyle(CircleLabelStyle())
            .buttonBorderShape(.circle)
            .menuIndicator(.hidden)
            .environment(\.progressReplacesLabel, true)
            .frame(width: side, height: side)
    }

    @ViewBuilder
    private func styled(_ content: Content) -> some View {
        switch look {
        case .bar?: menus(content.buttonStyle(.glass).foregroundStyle(symbol(.primary)))
        case .action?: menus(content.buttonStyle(.glass).foregroundStyle(symbol(.tint)))
        case .prominent?: menus(content.buttonStyle(.glassProminent))
        case nil: content.buttonStyle(.glass)
        }
    }

    private func symbol(_ style: some ShapeStyle) -> AnyShapeStyle {
        isEnabled ? AnyShapeStyle(style) : AnyShapeStyle(.tertiary)
    }

    private func menus(_ content: some View) -> some View {
        #if os(macOS)
        content.menuStyle(GlassCircleMenuStyle(side: side))
        #else
        content.menuStyle(.button)
        #endif
    }
}

private struct CircleLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label(configuration)
            .labelStyle(.iconOnly)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if os(macOS)
private struct GlassCircleMenuStyle: MenuStyle {
    let side: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        Menu(configuration)
            .menuStyle(.button)
            .buttonStyle(GlassCircleMenuLabelStyle(side: side))
    }
}

private struct GlassCircleMenuLabelStyle: ButtonStyle {
    let side: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: side, height: side)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
    }
}

private struct FormRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? AnyShapeStyle(Theme.destructive) : AnyShapeStyle(.tint))
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}
#endif
