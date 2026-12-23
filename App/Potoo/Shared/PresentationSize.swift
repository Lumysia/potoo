import SwiftUI

/// The size is exact: an ideal one is taken once, so a Mac sheet that asks for `.fitted` stays as
/// tall as its first page whatever is pushed on it.
enum PresentationSize {
    static let width: CGFloat = 520
    static let popoverWidth: CGFloat = 360
    static let maximumHeight: CGFloat = 640
    static let sheetMaximumHeight: CGFloat = 720
    static let startingHeight: CGFloat = 320
    static let settingsPaneMinimumHeight: CGFloat = 240
    static let mainWindow = CGSize(width: 1200, height: 800)
    static let mainWindowMinimum = CGSize(width: 800, height: 540)
}

extension View {
    func sheetSize() -> some View {
        #if os(macOS)
        fitsPage(width: PresentationSize.width, maximumHeight: PresentationSize.sheetMaximumHeight)
            .inputLayer()
        #else
        presentationSizing(.form)
            .inputLayer()
        #endif
    }

    func popoverSize() -> some View {
        fitsPage(width: PresentationSize.popoverWidth)
            .inputLayer()
    }

    func settingsPaneSize() -> some View {
        frame(width: PresentationSize.width)
            .modifier(FitsContentHeight(heights: PresentationSize.settingsPaneMinimumHeight...PresentationSize.maximumHeight, countsBars: false, animation: nil))
    }

    private func fitsPage(width: CGFloat, maximumHeight: CGFloat = PresentationSize.maximumHeight) -> some View {
        frame(width: width)
            .modifier(FitsContentHeight(heights: 0...maximumHeight, countsBars: true, animation: nil))
    }

    func floatingPanelSize(maximumHeight: CGFloat) -> some View {
        frame(maxWidth: PresentationSize.popoverWidth)
            .modifier(FitsContentHeight(heights: 0...min(maximumHeight, PresentationSize.maximumHeight), countsBars: true, animation: .spring(duration: 0.4, bounce: 0.2)))
    }
}

extension View {
    /// A scroll view with nothing in it has no height to fit, so the presentation keeps its own
    /// size instead of closing around the bars alone.
    func reportsContentHeight() -> some View {
        modifier(ReportsContentHeight())
    }
}

extension View {
    func fillsPresentationHeight() -> some View {
        modifier(FillsPresentationHeight())
    }
}

/// On the Mac a covered page stays where it is and gives no sign when it is in front again, so its
/// place in the list says so.
@MainActor @Observable
private final class ContentFit {
    private struct Page {
        let id: UUID
        var extent: ContentExtent
        var before: ContentExtent?
    }

    private var pages: [Page] = []
    /// It only grows: bars whose inset changes as the presentation resizes would resize it again
    /// within the same layout, and AppKit ends a window whose layout never settles.
    private(set) var barsHeight: CGFloat = 0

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

    /// A height that goes back to the one just before is flipping with the size it is given, so the
    /// larger one stays and the presentation settles.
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

/// `countsBars` is off for a window's toolbar: its inset changes while the window resizes, so
/// counting it would resize the window again within the same layout.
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
