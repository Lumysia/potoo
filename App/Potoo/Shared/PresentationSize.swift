import SwiftUI

/// How sheets, popovers, floating panels and the Mac's Settings window are sized, following
/// Apple's guidance on each platform. iPhone sheets rest at the system's large detent, iPad sheets
/// use the form sheet size, and where Apple asks only for a size that suits the content (Mac
/// sheets, popovers, the Settings window's panes) the presentation is exactly as tall as the page
/// in front, up to a cap, and scrolls beyond it. The size is exact, since an ideal one is taken
/// once and kept: a Mac sheet that asks for `.fitted` stays as tall as its first page whatever is
/// pushed on it.
enum PresentationSize {
    static let width: CGFloat = 520
    static let popoverWidth: CGFloat = 360
    static let maximumHeight: CGFloat = 640
    /// The tallest a Mac sheet gets: most of the main window's first height, so a person's page
    /// or a group's info fits whole there instead of scrolling past the sheet's bar.
    static let sheetMaximumHeight: CGFloat = 720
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
    /// Sizes a sheet: the form sheet on iPad, as tall as its page on the Mac. The Mac's sheet
    /// follows the frame it is given, which `.fitted` does not. The sheet is a layer of commands
    /// of its own (`inputLayer`).
    func sheetSize() -> some View {
        #if os(macOS)
        fitsPage(width: PresentationSize.width, maximumHeight: PresentationSize.sheetMaximumHeight)
            .inputLayer()
        #else
        presentationSizing(.form)
            .inputLayer()
        #endif
    }

    /// Sizes a popover to the page it shows, never taller than `maximumHeight`.
    func popoverSize() -> some View {
        fitsPage(width: PresentationSize.popoverWidth)
            .inputLayer()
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

    private func fitsPage(width: CGFloat, maximumHeight: CGFloat = PresentationSize.maximumHeight) -> some View {
        frame(width: width)
            .modifier(FitsContentHeight(heights: 0...maximumHeight, countsBars: true, animation: nil))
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

/// The pages of a presentation that tell it their size, in the order they came to the front, so the
/// last one is the page in front. A page counts from when it appears until it disappears. On the
/// Mac a page covered by another one stays where it is and gives no sign when it is in front
/// again, so its place in the list is what says it is.
@MainActor @Observable
private final class ContentFit {
    private struct Page {
        let id: UUID
        var extent: ContentExtent
        var before: ContentExtent?
    }

    private var pages: [Page] = []
    /// How much of the scroll view the bars over the content cover, top and bottom together. A
    /// page doesn't know it until it is laid out, and the next page has the same bars, so the
    /// presentation doesn't shrink around a new page for the moment before it says so. It only
    /// grows: bars whose inset changes as the presentation resizes would otherwise resize it again
    /// within the same layout, and AppKit ends a window whose layout never settles.
    private(set) var barsHeight: CGFloat = 0

    /// How tall the content in front is, whatever room it has, without the bars over it.
    var contentHeight: CGFloat? {
        switch pages.last?.extent {
        case .filled(let height, _): height
        case .fills: .infinity
        case .empty, nil: nil
        }
    }

    func show(_ id: UUID, _ extent: ContentExtent) {
        if pages.last?.id == id, pages.last?.extent == extent { return }
        pages.removeAll { $0.id == id }
        pages.append(Page(id: id, extent: extent))
        remember(extent)
    }

    /// A page whose height goes back to the one it had just before is flipping with the size it
    /// is given, so it keeps the larger of the two and the presentation settles.
    func change(_ id: UUID, _ extent: ContentExtent) {
        guard let index = pages.firstIndex(where: { $0.id == id }) else { return }
        let page = pages[index]
        let settled = extent == page.before ? page.extent.larger(extent) : extent
        if settled != page.extent {
            pages[index].before = page.extent
            pages[index].extent = settled
        }
        remember(extent)
    }

    func hide(_ id: UUID) {
        pages.removeAll { $0.id == id }
    }

    private func remember(_ extent: ContentExtent) {
        if case .filled(_, let bars) = extent, bars > barsHeight { barsHeight = bars }
    }
}

/// What a page holds: nothing, content `height` tall under bars `bars` tall, or as much room as
/// it can have.
private enum ContentExtent: Equatable {
    case empty
    case filled(height: CGFloat, bars: CGFloat)
    case fills

    func larger(_ other: ContentExtent) -> ContentExtent {
        switch (self, other) {
        case (.filled(let a, _), .filled(let b, _)): a >= b ? self : other
        case (.empty, _): other
        default: self
        }
    }
}

private extension EnvironmentValues {
    @Entry var contentFit: ContentFit?
}

private struct ReportsContentHeight: ViewModifier {
    @Environment(\.contentFit) private var fit
    @State private var page = UUID()
    @State private var extent = ContentExtent.empty

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: ContentExtent.self) { geometry in
                guard geometry.contentSize.height > 0 else { return .empty }
                return .filled(height: geometry.contentSize.height.rounded(.up), bars: (geometry.contentInsets.top + geometry.contentInsets.bottom).rounded(.up))
            } action: { _, new in
                extent = new
                fit?.change(page, new)
            }
            .onAppear { fit?.show(page, extent) }
            .onDisappear { fit?.hide(page) }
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
    @State private var page = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { fit?.show(page, .fills) }
            .onDisappear { fit?.hide(page) }
    }
}
