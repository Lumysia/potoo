import SwiftUI

/// How sheets, popovers, floating panels and the Mac's Settings window are sized, following
/// Apple's guidance on each platform. iPhone sheets rest at the system's large detent, iPad sheets
/// use the form sheet size, and where Apple asks only for a size that suits the content (Mac
/// sheets, popovers, the Settings window's panes) the presentation fits its content, grows up to
/// a cap and then scrolls.
enum PresentationSize {
    static let width: CGFloat = 520
    static let popoverWidth: CGFloat = 360
    static let maximumHeight: CGFloat = 640
    /// A presentation's height before its content has said how tall it is, and the height of
    /// content that never says, such as a placeholder.
    static let startingHeight: CGFloat = 320
    /// The shortest a pane of the Mac's Settings window gets, so a pane with little in it still
    /// reads as a window.
    static let settingsPaneMinimumHeight: CGFloat = 240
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

    /// Sizes a popover to the page it shows, never taller than `maximumHeight`. The size is exact,
    /// not an ideal one the popover may take or leave: a list has no height of its own to be
    /// fitted to, so a popover left to ask for one opened as tall as its bar and a clipped row.
    func popoverSize() -> some View {
        frame(width: PresentationSize.popoverWidth)
            .modifier(FitsContentHeight(heights: 0...PresentationSize.maximumHeight, countsBars: true, animation: nil))
    }

    /// Sizes a pane of the Mac's Settings window. The window takes the size of the pane in front
    /// and people don't resize it, as Apple's guidance for settings windows asks: the pane is
    /// `width` wide and as tall as its content, between `settingsPaneMinimumHeight` and
    /// `maximumHeight`, past which it scrolls. Since the pane's size is exact, the window never
    /// keeps a size the pane doesn't have, whatever size the system saved for it earlier.
    func settingsPaneSize() -> some View {
        frame(width: PresentationSize.width)
            .modifier(FitsContentHeight(heights: PresentationSize.settingsPaneMinimumHeight...PresentationSize.maximumHeight, countsBars: false, animation: nil))
    }

    private func fittedToContent(width: CGFloat) -> some View {
        modifier(FittedToContent(width: width))
    }

    /// Sizes a panel that floats over other content (the in-game menu) to the page it shows,
    /// never taller than `maximumHeight`, growing and shrinking on a spring as its pages change.
    func floatingPanelSize(maximumHeight: CGFloat) -> some View {
        frame(maxWidth: PresentationSize.popoverWidth)
            .modifier(FitsContentHeight(heights: 0...min(maximumHeight, PresentationSize.maximumHeight), countsBars: true, animation: .spring(duration: 0.4, bounce: 0.2)))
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
    /// How tall the content in front is, whatever room it has, without the bars over it.
    var contentHeight: CGFloat?
    /// How much of the scroll view the bars over the content cover, top and bottom together.
    var barsHeight: CGFloat = 0
}

/// What a scroll view holds: nothing, or content `height` tall under bars `bars` tall, which
/// together are `overflow` more than the room it has.
private enum ContentExtent: Equatable {
    case empty
    case filled(height: CGFloat, bars: CGFloat, overflow: CGFloat)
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
                let bars = geometry.contentInsets.top + geometry.contentInsets.bottom
                return .filled(height: geometry.contentSize.height, bars: bars, overflow: geometry.contentSize.height + bars - geometry.containerSize.height)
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
        case .filled(let height, let bars, let overflow):
            fit?.overflow = overflow
            fit?.contentHeight = height
            fit?.barsHeight = bars
        case .empty:
            fit?.overflow = nil
            fit?.contentHeight = nil
            fit?.barsHeight = 0
        case nil:
            break
        }
    }
}

/// Makes content exactly as tall as the scroll content it shows, within `heights`, so whatever
/// presents it takes that height and nothing else. `countsBars` adds the bars over the content
/// when they are the presentation's own, as a panel's navigation bar is. A window's toolbar is
/// not: the window adds its room itself, and the inset it lays over the content changes while
/// the window resizes, so counting it would resize the window again within the same layout.
private struct FitsContentHeight: ViewModifier {
    let heights: ClosedRange<CGFloat>
    let countsBars: Bool
    let animation: Animation?
    @State private var fit = ContentFit()

    func body(content: Content) -> some View {
        content
            .environment(\.contentFit, fit)
            .frame(height: height)
            .animation(animation, value: fit.contentHeight)
    }

    private var height: CGFloat {
        let wanted = fit.contentHeight.map { ($0 + (countsBars ? fit.barsHeight : 0)).rounded(.up) } ?? PresentationSize.startingHeight
        return min(max(wanted, heights.lowerBound), heights.upperBound)
    }
}

private struct FillsPresentationHeight: ViewModifier {
    @Environment(\.contentFit) private var fit

    func body(content: Content) -> some View {
        content.onAppear { fit?.contentHeight = .infinity }
    }
}
