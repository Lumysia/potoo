import SwiftUI

/// How sheets, popovers and the Mac's Settings window are sized, following Apple's guidance on
/// each platform. iPhone sheets rest at the system's large detent, iPad sheets use the form sheet
/// size, and where Apple asks only for a size that suits the content (Mac sheets, popovers, the
/// Settings window) the presentation fits its content, grows up to a cap and then scrolls.
enum PresentationSize {
    static let width: CGFloat = 520
    static let popoverWidth: CGFloat = 360
    static let maximumHeight: CGFloat = 640
    /// A panel's height before its content has said how tall it is.
    static let panelStartingHeight: CGFloat = 320
}

extension View {
    /// Sizes a sheet: the form sheet on iPad, fitted to its content on the Mac.
    func sheetSize() -> some View {
        #if os(macOS)
        fittedToContent(width: PresentationSize.width)
            .presentationSizing(.form.fitted(horizontal: false, vertical: true))
        #else
        presentationSizing(.form)
        #endif
    }

    /// Sizes a popover to its content; on iPhone it becomes a sheet.
    func popoverSize() -> some View {
        fittedToContent(width: PresentationSize.popoverWidth)
            .presentationCompactAdaptation(.sheet)
    }

    /// Sizes a window such as the Mac's Settings window to its content.
    func windowSize() -> some View {
        fittedToContent(width: PresentationSize.width)
    }

    private func fittedToContent(width: CGFloat) -> some View {
        modifier(FittedToContent(width: width))
    }

    /// Sizes a panel that floats over other content (the in-game menu) to what it shows, never
    /// taller than `maximumHeight`, and lets it grow and shrink on a spring as its pages change.
    func floatingPanelSize(maximumHeight: CGFloat) -> some View {
        modifier(FittedToContent(
            width: PresentationSize.popoverWidth,
            maximumHeight: min(maximumHeight, PresentationSize.maximumHeight),
            startingHeight: PresentationSize.panelStartingHeight,
            animation: .spring(duration: 0.4, bounce: 0.2)
        ))
        .fixedSize()
    }
}

extension View {
    /// Tells the presentation around this scroll view (a form or a list) how tall its content is,
    /// so a presentation sized to its content can fit it. Outside such a presentation it does
    /// nothing.
    func reportsContentHeight() -> some View {
        modifier(ReportsContentHeight())
    }
}

@MainActor @Observable
private final class ContentFit {
    var overflow: CGFloat?
}

private extension EnvironmentValues {
    @Entry var contentFit: ContentFit?
}

private struct FittedToContent: ViewModifier {
    let width: CGFloat
    var maximumHeight = PresentationSize.maximumHeight
    var startingHeight: CGFloat?
    var animation: Animation?
    @State private var height: CGFloat = 0
    @State private var fit = ContentFit()

    func body(content: Content) -> some View {
        content
            .environment(\.contentFit, fit)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
            .frame(idealWidth: width, idealHeight: idealHeight)
            .animation(animation, value: idealHeight)
    }

    private var idealHeight: CGFloat? {
        guard let overflow = fit.overflow, height > 0 else { return startingHeight }
        return min((height + overflow).rounded(.up), maximumHeight)
    }
}

private struct ReportsContentHeight: ViewModifier {
    @Environment(\.contentFit) private var fit

    func body(content: Content) -> some View {
        content.onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom - geometry.containerSize.height
        } action: { _, overflow in
            fit?.overflow = overflow
        }
    }
}
