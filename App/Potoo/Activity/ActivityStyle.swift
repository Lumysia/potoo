import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum ActivityStyle {
    static let feedWidth: CGFloat = 560
    static let cardRadius: CGFloat = 26
    static let mediaRadius: CGFloat = 18
    static let gap: CGFloat = 12
    static let wideHero: CGFloat = 500
    static let sidebarWidth: CGFloat = 320
    static let sidebarFrom: CGFloat = 900

    #if os(macOS)
    static let page = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
    #else
    static let page = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    #endif
}

extension View {
    func activityCard() -> some View {
        background(ActivityStyle.card, in: .rect(cornerRadius: ActivityStyle.cardRadius))
            #if os(iOS)
            .contentShape(.contextMenuPreview, .rect(cornerRadius: ActivityStyle.cardRadius))
            #endif
    }
}

/// The buttons under a post or the composer: side by side, or one under another when the text is
/// so large that they wouldn't fit a line.
struct ActivityChips<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout { content }
            .font(.subheadline.weight(.semibold))
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            .foregroundStyle(.primary)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
    }
}
