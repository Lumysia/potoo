import SwiftUI

/// How sheets, popovers and the Mac's Settings window are sized, following Apple's guidance on
/// each platform. iPhone sheets rest at the system's large detent, iPad sheets use the form sheet
/// size, and where Apple asks only for a size that suits the content (Mac sheets, popovers, the
/// Settings window) the presentation fits its content, grows up to a cap and then scrolls.
enum PresentationSize {
    static let width: CGFloat = 520
    static let popoverWidth: CGFloat = 360
    static let maximumHeight: CGFloat = 640
    /// A floating panel's height before its content has said how tall it is.
    static let panelStartingHeight: CGFloat = 320
    /// The Mac's main window the first time it opens: room for the sidebar, a row of covers and
    /// the Home banner on a laptop display, about what the App Store and Games open at. After
    /// that the system brings back the size it was left at.
    static let mainWindow = CGSize(width: 1200, height: 800)
    /// The smallest the Mac's main window gets, where the sidebar and one column still fit.
    static let mainWindowMinimum = CGSize(width: 800, height: 540)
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

    /// Sizes a panel that floats over other content (the in-game menu) to the page it shows,
    /// never taller than `maximumHeight`, growing and shrinking on a spring as its pages change.
    func floatingPanelSize(maximumHeight: CGFloat) -> some View {
        modifier(FloatingPanelSize(maximumHeight: min(maximumHeight, PresentationSize.maximumHeight)))
    }
}

extension View {
    /// Tells the presentation around this scroll view (a form or a list) how tall its content is,
    /// so a presentation sized to its content can fit it. A scroll view with nothing in it, as
    /// while a page loads or shows only its empty state, has no height to fit, and the
    /// presentation keeps its own size instead of closing around the bars alone. Outside such a
    /// presentation it does nothing.
    func reportsContentHeight() -> some View {
        modifier(ReportsContentHeight())
    }
}

extension View {
    /// Tells a presentation sized to its content that this page takes all the height it may
    /// have, as a chat does, whose messages have no height of their own to fit.
    func fillsPresentationHeight() -> some View {
        modifier(FillsPresentationHeight())
    }
}

@MainActor @Observable
private final class ContentFit {
    /// How much taller the content in front is than the room it has; negative when it has room to spare.
    var overflow: CGFloat?
    /// How tall the content in front is with its bars, whatever room it has.
    var contentHeight: CGFloat?
}

/// What a scroll view holds: nothing, or content `height` tall with its bars, which is
/// `overflow` more than the room it has.
private enum ContentExtent: Equatable {
    case empty
    case filled(height: CGFloat, overflow: CGFloat)
}

private extension EnvironmentValues {
    @Entry var contentFit: ContentFit?
}

private struct FittedToContent: ViewModifier {
    let width: CGFloat
    @State private var height: CGFloat = 0
    @State private var fit = ContentFit()

    func body(content: Content) -> some View {
        content
            .environment(\.contentFit, fit)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
            .frame(idealWidth: width, idealHeight: idealHeight)
    }

    private var idealHeight: CGFloat? {
        guard let overflow = fit.overflow, height > 0 else { return nil }
        return min((height + overflow).rounded(.up), PresentationSize.maximumHeight)
    }
}

private struct ReportsContentHeight: ViewModifier {
    @Environment(\.contentFit) private var fit
    @State private var extent: ContentExtent?

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: ContentExtent.self) { geometry in
                guard geometry.contentSize.height > 0 else { return .empty }
                let height = geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
                return .filled(height: height, overflow: height - geometry.containerSize.height)
            } action: { _, new in
                extent = new
                report(new)
            }
            .onAppear { report(extent) }
    }

    /// A page says its size again when it comes back to the front, since the page that covered
    /// it said its own meanwhile.
    private func report(_ extent: ContentExtent?) {
        switch extent {
        case .filled(let height, let overflow):
            fit?.overflow = overflow
            fit?.contentHeight = height
        case .empty:
            fit?.overflow = nil
            fit?.contentHeight = nil
        case nil:
            break
        }
    }
}

private struct FloatingPanelSize: ViewModifier {
    let maximumHeight: CGFloat
    @State private var fit = ContentFit()

    func body(content: Content) -> some View {
        content
            .environment(\.contentFit, fit)
            .frame(maxWidth: PresentationSize.popoverWidth)
            .frame(height: min(fit.contentHeight?.rounded(.up) ?? PresentationSize.panelStartingHeight, maximumHeight))
            .animation(.spring(duration: 0.4, bounce: 0.2), value: fit.contentHeight)
    }
}

private struct FillsPresentationHeight: ViewModifier {
    @Environment(\.contentFit) private var fit

    func body(content: Content) -> some View {
        content.onAppear { fit?.contentHeight = .infinity }
    }
}
