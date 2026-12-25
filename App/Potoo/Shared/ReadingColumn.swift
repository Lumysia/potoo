import SwiftUI

enum ReadingColumn {
    static let width: CGFloat = 640
}

extension View {
    func readingColumn(_ width: CGFloat = ReadingColumn.width) -> some View {
        modifier(ReadingColumnMargins(width: width))
    }

    func inReadingColumn() -> some View {
        frame(maxWidth: ReadingColumn.width).frame(maxWidth: .infinity)
    }
}

private struct ReadingColumnMargins: ViewModifier {
    let width: CGFloat
    @State private var available: CGFloat = 0

    func body(content: Content) -> some View {
        let spare = (available - width) / 2
        content
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { available = $0 }
            .contentMargins(.horizontal, spare > 0 ? spare : nil, for: .scrollContent)
    }
}
