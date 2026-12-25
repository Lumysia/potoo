import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum ActivityStyle {
    static let feedWidth: CGFloat = 560
    static let mediaRadius: CGFloat = 26
    static let gap: CGFloat = 12
    static let mediaInset: CGFloat = 12
    static let wideHero: CGFloat = 500
    static let sidebarWidth: CGFloat = 320
    static let sidebarFrom: CGFloat = 900
    static let besideFeedWidth: CGFloat = 1000

    static func hasSidebar(width: CGFloat, isShort: Bool) -> Bool {
        !isShort && width >= sidebarFrom
    }

    static func columnWidth(isShort: Bool) -> CGFloat {
        isShort ? besideFeedWidth : feedWidth
    }

    #if os(macOS)
    static let page = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
    #else
    static let page = Color(uiColor: .systemBackground)
    static let card = Color(uiColor: .secondarySystemBackground)
    #endif
}

extension View {
    func feedSeparators() -> some View {
        alignmentGuide(.listRowSeparatorLeading) { _ in ActivityStyle.mediaInset }
            .alignmentGuide(.listRowSeparatorTrailing) { $0.width - ActivityStyle.mediaInset }
    }

    func activityPage() -> some View {
        #if os(iOS)
        scrollContentBackground(.hidden).background(ActivityStyle.page)
        #else
        self
        #endif
    }

    func activityCard() -> some View {
        #if os(iOS)
        listRowBackground(ActivityStyle.card)
        #else
        self
        #endif
    }
}
