import SwiftUI

/// The size is exact: an ideal one is taken once, so a Mac sheet that asks for `.fitted` stays as
/// tall as its first page whatever is pushed on it.
enum PresentationSize {
    static let width: CGFloat = 520
    static let guideWidth: CGFloat = 600
    static let popoverWidth: CGFloat = 360
    static let maximumHeight: CGFloat = 640
    static let sheetMaximumHeight: CGFloat = 720
    static let startingHeight: CGFloat = 320
    static let settingsSidebarWidth: CGFloat = 200
    static let settingsHeights: ClosedRange<CGFloat> = 420...900
    static let mainWindow = CGSize(width: 1200, height: 800)
    static let mainWindowMinimum = CGSize(width: 800, height: 540)
}

extension View {
    func sheetSize(width: CGFloat = PresentationSize.width) -> some View {
        #if os(macOS)
        fitsPage(width: width, maximumHeight: PresentationSize.sheetMaximumHeight)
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

    /// Beside a sidebar the page changes and the window doesn't, as in the Mac's System Settings.
    func settingsWindowSize() -> some View {
        frame(width: PresentationSize.settingsSidebarWidth + PresentationSize.width)
            .frame(minHeight: PresentationSize.settingsHeights.lowerBound, idealHeight: PresentationSize.maximumHeight, maxHeight: PresentationSize.settingsHeights.upperBound)
    }

    private func fitsPage(width: CGFloat, maximumHeight: CGFloat = PresentationSize.maximumHeight) -> some View {
        frame(width: width)
            .modifier(FitsContentHeight(maximumHeight: maximumHeight, animation: nil))
    }

    func floatingPanelSize(maximumHeight: CGFloat) -> some View {
        frame(maxWidth: PresentationSize.popoverWidth)
            .modifier(FitsContentHeight(maximumHeight: min(maximumHeight, PresentationSize.maximumHeight), animation: .spring(duration: 0.4, bounce: 0.2)))
    }
}

extension View {
    func reportsContentHeight(while follows: Bool = true) -> some View {
        modifier(ReportsContentHeight(follows: follows))
    }
}

extension View {
    func fillsPresentationHeight() -> some View {
        modifier(FillsPresentationHeight())
    }
}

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
    let follows: Bool
    @Environment(\.contentFit) private var fit
    @State private var page = UUID()
    @State private var extent = ContentExtent.empty

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: ContentExtent.self) { geometry in
                guard geometry.contentSize.height > 0 else { return .empty }
                return .filled(height: geometry.contentSize.height.rounded(.up), bars: (geometry.contentInsets.top + geometry.contentInsets.bottom).rounded(.up))
            } action: { _, new in
                guard follows else { return }
                extent = new
                fit?.change(page, new)
            }
            .onAppear { fit?.show(page, extent) }
            .onDisappear { fit?.hide(page) }
    }
}

private struct FitsContentHeight: ViewModifier {
    let maximumHeight: CGFloat
    let animation: Animation?
    @State private var fit = ContentFit()

    func body(content: Content) -> some View {
        content
            .environment(\.contentFit, fit)
            .frame(height: height)
            .animation(animation, value: fit.contentHeight)
    }

    private var height: CGFloat {
        let wanted = fit.contentHeight.map { ($0 + fit.barsHeight).rounded(.up) } ?? PresentationSize.startingHeight
        return min(wanted, maximumHeight)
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
