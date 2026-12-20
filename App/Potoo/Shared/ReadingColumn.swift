import SwiftUI

enum ReadingColumn {
    static let width: CGFloat = 640
}

extension View {
    func readingColumn() -> some View {
        modifier(ReadingColumnMargins())
    }

    func inReadingColumn() -> some View {
        frame(maxWidth: ReadingColumn.width).frame(maxWidth: .infinity)
    }
}

private struct ReadingColumnMargins: ViewModifier {
    @State private var available: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { available = $0 }
            .contentMargins(.horizontal, max(0, (available - ReadingColumn.width) / 2), for: .scrollContent)
    }
}
