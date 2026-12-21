import SwiftUI

/// How a round glass control looks, the one rule for all of them: a bar's control (a chat's "+"
/// and "⋯") has its symbol in the text colour; an action done once has it in the accent colour,
/// all alike, with none singled out; a setting that is on is filled with its colour and its
/// symbol is white. Anything that ends something is a red row in a list, never a circle, and a
/// disabled control is dimmed.
enum GlassCircleLook: Equatable {
    case bar, action, on(Color)
}

extension View {
    /// Draws the buttons and menus inside as round glass controls `side` wide. The circle is drawn
    /// by their button style, so all of it takes a click or a tap, and a menu is drawn by the same
    /// style so a button and a menu side by side look the same.
    func glassCircle(side: CGFloat, look: GlassCircleLook = .bar) -> some View {
        menuStyle(.button).menuIndicator(.hidden).buttonStyle(GlassCircleStyle(side: side, look: look))
    }

    /// The style of a menu whose look is its label alone, with no border or indicator, on every
    /// platform; the whole label, its content shape included, opens it.
    func bareMenu() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }

    /// Makes the buttons inside a form's rows read as rows on the Mac too: the name across the
    /// row in the accent colour, or red for one that ends something, as iOS draws them. The
    /// Mac's own form button is a small push button inside the row.
    @ViewBuilder
    func formRowButtons() -> some View {
        #if os(macOS)
        buttonStyle(FormRowButtonStyle())
        #else
        self
        #endif
    }
}

private struct GlassCircleStyle: ButtonStyle {
    let side: CGFloat
    let look: GlassCircleLook

    func makeBody(configuration: Configuration) -> some View {
        GlassCircle(label: configuration.label, side: side, look: look)
    }
}

private struct GlassCircle<Content: View>: View {
    let label: Content
    let side: CGFloat
    let look: GlassCircleLook
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        label
            .labelStyle(.iconOnly)
            .foregroundStyle(symbolStyle)
            .frame(width: side, height: side)
            .contentShape(.circle)
            .glassEffect(glass, in: .circle)
            .opacity(isEnabled ? 1 : 0.4)
    }

    private var symbolStyle: AnyShapeStyle {
        switch look {
        case .bar: AnyShapeStyle(.primary)
        case .action: AnyShapeStyle(.tint)
        case .on: AnyShapeStyle(Theme.onFill)
        }
    }

    private var glass: Glass {
        if case .on(let color) = look { .regular.tint(color).interactive() } else { .regular.interactive() }
    }
}

#if os(macOS)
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
