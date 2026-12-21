import SwiftUI

extension View {
    /// Draws a control as a round glass button `side` wide, tinted with the accent colour when
    /// prominent. The circle is drawn around the control rather than in its label, since the Mac
    /// draws a menu's label as a bare title and symbol and drops anything laid around them, and
    /// a button and a menu side by side must look the same.
    func glassCircle(side: CGFloat, isProminent: Bool = false) -> some View {
        labelStyle(.iconOnly)
            .foregroundStyle(isProminent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .frame(width: side, height: side)
            .contentShape(.circle)
            .glassEffect(isProminent ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .circle)
    }

    /// The style of a menu whose look is drawn around it, as `glassCircle` does: its label alone,
    /// with no border or indicator, on every platform.
    @ViewBuilder
    func bareMenu() -> some View {
        #if os(macOS)
        menuStyle(.borderlessButton).menuIndicator(.hidden)
        #else
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        #endif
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

#if os(macOS)
private struct FormRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}
#endif
