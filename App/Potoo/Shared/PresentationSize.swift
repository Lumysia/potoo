import SwiftUI

/// How sheets, popovers and the Mac's Settings window are sized, following Apple's guidance on
/// each platform. iPhone sheets rest at the system's large detent, iPad sheets use the form sheet
/// size, and where Apple asks only for a size that suits the content (Mac sheets, popovers, the
/// Settings window) the presentation fits its content, grows up to a cap and then scrolls.
enum PresentationSize {
    static let width: CGFloat = 520
    static let popoverWidth: CGFloat = 360
    static let maximumHeight: CGFloat = 640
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
}

private struct FittedToContent: ViewModifier {
    let width: CGFloat
    @State private var height: CGFloat = 0
    @State private var overflow: CGFloat?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom - geometry.containerSize.height
            } action: { _, overflow in
                self.overflow = overflow
            }
            .frame(idealWidth: width, idealHeight: idealHeight)
    }

    private var idealHeight: CGFloat? {
        guard let overflow, height > 0 else { return nil }
        return min((height + overflow).rounded(.up), PresentationSize.maximumHeight)
    }
}
