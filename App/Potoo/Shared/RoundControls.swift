import SwiftUI

/// How a round glass control looks, the one rule for all of them: a bar's control (a chat's "+"
/// and "⋯") has its symbol in the text colour; an action done once has it in the accent colour,
/// all alike, with none singled out; a setting is a toggle that looks like an action while off and
/// is filled with its colour while on; the one main action of a bar (Send) is filled with the
/// accent. Anything that ends something is a red row in a list, never a circle, and a disabled
/// control is dimmed.
enum GlassCircleLook: Equatable {
    case bar, action, prominent
}

extension View {
    /// Draws the buttons, menus and toggles inside as the system's round glass controls `side`
    /// wide: the glass button styles with a circle border, so all of the circle takes a click or a
    /// tap. The Mac draws a menu's label without the glass button style, so there a menu gets its
    /// glass from its own style.
    func glassCircle(side: CGFloat, look: GlassCircleLook = .bar) -> some View {
        modifier(GlassCircle(side: side, look: look))
    }

    /// The style of a menu whose look is its label alone, with no border or indicator, on every
    /// platform; the whole label, its content shape included, opens it.
    func bareMenu() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }

    /// Makes the buttons inside a form's rows read as rows on the Mac too: the name across the
    /// row in the accent colour, or red for one that ends something, as iOS draws them. The
    /// Mac's own form button is a small push button inside the row that draws no role.
    @ViewBuilder
    func formRowButtons() -> some View {
        #if os(macOS)
        buttonStyle(FormRowButtonStyle())
        #else
        self
        #endif
    }
}

/// A setting as a round glass toggle filled with `color` while on. On iPhone and iPad it is the
/// system's button toggle; the Mac's button toggle draws its on state as a white disc whatever
/// the tint, so there it is a glass button that turns prominent.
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
