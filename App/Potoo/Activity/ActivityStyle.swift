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

struct ActivityChipStyle: ButtonStyle {
    var height: CGFloat = 40

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: height)
            .background(.fill.tertiary, in: .capsule)
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.snappy, value: configuration.isPressed)
    }
}
