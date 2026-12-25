import PotooAppModel
import SwiftUI

extension EnvironmentValues {
    @Entry var isInTab = false
}

extension View {
    func roomPill(_ isWanted: Bool = true) -> some View {
        modifier(RoomPill(isWanted: isWanted))
    }
}

private struct RoomPill: ViewModifier {
    let isWanted: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.isInTab) private var isInTab
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var height
    #endif

    private static let widest: CGFloat = 420

    private var isShown: Bool {
        #if os(iOS)
        isWanted && isInTab && height == .compact
        #else
        isWanted && isInTab
        #endif
    }

    func body(content: Content) -> some View {
        content.toolbar {
            if isShown, let now = app.play.now {
                ToolbarItem(placement: .roomPill) {
                    NowBar(now: now, badge: 28, showsDetail: true)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: Self.widest)
                        .controllerFocus(isInBar: true, shape: .capsule) { open(now) }
                }
                if now.room != nil, let chat = app.play.chat {
                    ToolbarItem(placement: .roomPill) {
                        Button("Room Chat", systemImage: "bubble.left") { open(now) }
                            .badge(chat.unread)
                            .controllerFocus(isInBar: true, shape: .circle) { open(now) }
                            .accessibilityHint(Text("Shows the room"))
                    }
                }
            }
        }
    }

    private func open(_ now: NowPlaying) {
        NowBar.open(now, in: app)
    }
}

private extension ToolbarItemPlacement {
    static var roomPill: ToolbarItemPlacement {
        #if os(macOS)
        .primaryAction
        #else
        .principal
        #endif
    }
}
